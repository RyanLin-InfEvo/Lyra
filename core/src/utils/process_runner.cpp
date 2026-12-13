/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#ifdef _WIN32
#error "Windows is not supported by ProcessRunner"
#endif

#include "process_runner.h"
#include <algorithm>
#include <cerrno>
#include <chrono>
#include <climits>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <thread>
#include <unistd.h>

namespace lyra {
namespace utils {

namespace {

struct SafeFD {
    int fd = -1;
    SafeFD() = default;
    explicit SafeFD(int f) : fd(f) {}
    ~SafeFD() {
        if (fd != -1) {
            ::close(fd);
        }
    }
    void close() {
        if (fd != -1) {
            ::close(fd);
            fd = -1;
        }
    }
    int get() const { return fd; }
};

struct SafeProcess {
    pid_t pid = -1;
    bool reaped = false;
    explicit SafeProcess(pid_t p) : pid(p) {}
    ~SafeProcess() {
        kill_and_reap();
    }
    void kill_and_reap() {
        if (pid != -1 && !reaped) {
            // Kill the child's process group first (reaps any subshells/grandchildren), then the PID itself.
            ::kill(-pid, SIGKILL);
            ::kill(pid, SIGKILL);
            int status = 0;
            pid_t res;
            do {
                res = ::waitpid(pid, &status, 0);
            } while (res == -1 && errno == EINTR);
            reaped = true;
        }
    }
    void disarm() { reaped = true; }
};

// Resolves executable against PATH in the parent process BEFORE fork(), keeping child 100% async-signal-safe.
std::string resolve_executable_path(const std::string &prog, const char *path_env) {
    if (prog.empty() || prog.find('/') != std::string::npos) {
        return prog;
    }

    const std::string search_path = (path_env != nullptr && path_env[0] != '\0')
                                        ? std::string(path_env)
                                        : std::string("/bin:/usr/bin");

    size_t start = 0;
    while (start <= search_path.size()) {
        size_t end = search_path.find(':', start);
        if (end == std::string::npos) {
            end = search_path.size();
        }
        std::string dir = search_path.substr(start, end - start);
        if (dir.empty()) {
            dir = ".";
        }
        std::string candidate = dir;
        if (candidate.back() != '/') {
            candidate.push_back('/');
        }
        candidate.append(prog);

        struct stat st{};
        if (::stat(candidate.c_str(), &st) == 0 &&
            S_ISREG(st.st_mode) &&
            ::access(candidate.c_str(), X_OK) == 0) {
            return candidate;
        }

        if (end == search_path.size()) {
            break;
        }
        start = end + 1;
    }

    // Fall back to original name so execve fails with ENOENT and child exits 127.
    return prog;
}

} // namespace

tl::expected<int, std::string> ProcessRunner::run(
    const std::vector<std::string> &args,
    std::function<void(const uint8_t *data, size_t size)> callback,
    size_t max_output_size,
    std::chrono::milliseconds timeout) {
    if (args.empty() || args[0].empty()) {
        return tl::unexpected("Arguments list is empty");
    }
    if (timeout <= std::chrono::milliseconds::zero()) {
        return tl::unexpected("Process timeout must be positive");
    }

    // Prepare argv, allowlisted envp, and resolved executable path BEFORE fork()
    // so the post-fork child performs zero heap allocations or non-async-signal-safe calls.
    std::vector<char *> argv;
    argv.reserve(args.size() + 1);
    for (const auto &arg : args) {
        argv.push_back(const_cast<char *>(arg.c_str()));
    }
    argv.push_back(nullptr);

    static constexpr const char *kAllowedEnvVars[] = {"PATH", "LANG", "LC_ALL", "TZ", "TMPDIR"};
    std::vector<std::string> env_storage;
    env_storage.reserve(sizeof(kAllowedEnvVars) / sizeof(kAllowedEnvVars[0]));
    const char *allowed_path_val = nullptr;
    for (const char *name : kAllowedEnvVars) {
        if (const char *val = std::getenv(name); val != nullptr) {
            if (std::strcmp(name, "PATH") == 0) {
                allowed_path_val = val;
            }
            env_storage.emplace_back(std::string(name) + "=" + val);
        }
    }

    std::vector<char *> envp;
    envp.reserve(env_storage.size() + 1);
    for (auto &entry : env_storage) {
        envp.push_back(entry.data());
    }
    envp.push_back(nullptr);

    const std::string resolved_exec = resolve_executable_path(args[0], allowed_path_val);
    const char *exec_path_cstr = resolved_exec.c_str();
    char *const *argv_data = argv.data();
    char *const *envp_data = envp.data();

    int pipe_fds[2] = {-1, -1};
    if (::pipe2(pipe_fds, O_CLOEXEC) == -1) {
        return tl::unexpected("Failed to create pipe: " + std::string(strerror(errno)));
    }
    SafeFD read_fd(pipe_fds[0]);
    SafeFD write_fd(pipe_fds[1]);
    const int read_fd_raw = read_fd.get();
    const int write_fd_raw = write_fd.get();

    pid_t pid = ::fork();
    if (pid == -1) {
        return tl::unexpected("Failed to fork: " + std::string(strerror(errno)));
    }

    if (pid == 0) {
        // Child process: strictly async-signal-safe syscalls only.
        ::setpgid(0, 0);
        ::close(read_fd_raw);

        // Redirect stdin to /dev/null to prevent child from hanging on parent's stdin
        if (int dev_null = ::open("/dev/null", O_RDONLY | O_CLOEXEC); dev_null != -1) {
            if (dev_null != STDIN_FILENO) {
                ::dup2(dev_null, STDIN_FILENO);
                ::close(dev_null);
            }
        } else {
            ::close(STDIN_FILENO);
        }

        // Redirect stdout to pipe (dup2 clears FD_CLOEXEC on STDOUT_FILENO)
        if (::dup2(write_fd_raw, STDOUT_FILENO) == -1) {
            ::_exit(127);
        }
        if (write_fd_raw != STDOUT_FILENO) {
            ::close(write_fd_raw);
        }

        ::execve(exec_path_cstr, argv_data, envp_data);
        ::_exit(127);
    }

    // Parent process
    write_fd.close();
    SafeProcess child_proc(pid);

    const auto deadline = std::chrono::steady_clock::now() + timeout;
    uint8_t buffer[4096];
    size_t total_read_bytes = 0;
    bool limit_exceeded = false;
    bool timed_out = false;
    std::string read_error_msg;

    while (true) {
        const auto now = std::chrono::steady_clock::now();
        if (now >= deadline) {
            timed_out = true;
            break;
        }

        const auto remaining_ms =
            std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count();
        int poll_timeout_ms = static_cast<int>(std::min<int64_t>(remaining_ms, INT_MAX));
        if (poll_timeout_ms == 0) {
            poll_timeout_ms = 1;
        }

        struct pollfd pfd{};
        pfd.fd = read_fd.get();
        pfd.events = POLLIN;
        pfd.revents = 0;

        int poll_res = ::poll(&pfd, 1, poll_timeout_ms);
        if (poll_res < 0) {
            if (errno == EINTR) {
                continue;
            }
            read_error_msg = "Poll error: " + std::string(strerror(errno));
            break;
        }
        if (poll_res == 0) {
            if (std::chrono::steady_clock::now() >= deadline) {
                timed_out = true;
                break;
            }
            continue;
        }

        if (pfd.revents & (POLLIN | POLLHUP | POLLERR)) {
            ssize_t bytes_read = ::read(read_fd.get(), buffer, sizeof(buffer));
            if (bytes_read < 0) {
                if (errno == EINTR) {
                    continue;
                }
                read_error_msg = "Read error: " + std::string(strerror(errno));
                break;
            }
            if (bytes_read == 0) {
                // EOF reached
                break;
            }

            if (max_output_size > 0 &&
                (total_read_bytes + static_cast<size_t>(bytes_read)) > max_output_size) {
                limit_exceeded = true;
                break;
            }

            if (callback) {
                callback(buffer, static_cast<size_t>(bytes_read));
            }
            total_read_bytes += static_cast<size_t>(bytes_read);
        } else if (pfd.revents & POLLNVAL) {
            read_error_msg = "Poll error: invalid pipe file descriptor";
            break;
        }
    }

    read_fd.close();

    if (timed_out) {
        child_proc.kill_and_reap();
        return tl::unexpected("Process timed out after " + std::to_string(timeout.count()) + " ms");
    }

    if (limit_exceeded) {
        child_proc.kill_and_reap();
        return tl::unexpected("Output limit exceeded limit of " + std::to_string(max_output_size) + " bytes");
    }

    if (!read_error_msg.empty()) {
        child_proc.kill_and_reap();
        return tl::unexpected(read_error_msg);
    }

    // Reap child while honoring the remaining timeout budget (in case child closed stdout before exiting).
    int status = 0;
    pid_t res = 0;
    while (true) {
        res = ::waitpid(pid, &status, WNOHANG);
        if (res == pid) {
            break;
        }
        if (res == -1) {
            if (errno == EINTR) {
                continue;
            }
            break;
        }
        // res == 0: child still running after closing stdout
        const auto now = std::chrono::steady_clock::now();
        if (now >= deadline) {
            child_proc.kill_and_reap();
            return tl::unexpected("Process timed out after " + std::to_string(timeout.count()) + " ms");
        }
        const auto sleep_for = std::min<std::chrono::milliseconds>(
            std::chrono::milliseconds(5),
            std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now) + std::chrono::milliseconds(1));
        std::this_thread::sleep_for(sleep_for);
    }

    child_proc.disarm(); // Child already waited for

    if (res == -1) {
        return tl::unexpected("Failed to wait for child process: " + std::string(strerror(errno)));
    }

    if (WIFEXITED(status)) {
        return WEXITSTATUS(status);
    } else if (WIFSIGNALED(status)) {
        return tl::unexpected("Child process terminated by signal " + std::to_string(WTERMSIG(status)));
    } else {
        return tl::unexpected("Child process terminated abnormally");
    }
}

} // namespace utils
} // namespace lyra
