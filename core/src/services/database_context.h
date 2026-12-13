// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include <SQLiteCpp/SQLiteCpp.h>
#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <tl/expected.hpp>
#include <type_traits>

namespace lyra {

namespace detail {
template <typename T>
struct is_expected_type : std::false_type {};

template <typename T, typename E>
struct is_expected_type<tl::expected<T, E>> : std::true_type {};

template <typename T>
inline constexpr bool is_expected_v = is_expected_type<std::decay_t<T>>::value;
} // namespace detail

/**
 * @brief Interface for transaction management.
 * Ensures RAII-based commit/rollback and thread-safety.
 */
class ITransaction {
  public:
    virtual ~ITransaction() = default;
    virtual void commit() = 0;
};

/**
 * @brief Runtime SQLite PRAGMA settings propagated across all thread-local connections.
 */
struct DatabaseRuntimeSettings {
    int cache_size_kb{128 * 1024};
    int64_t mmap_size_bytes{536870912};
    int busy_timeout_ms{30000};
    int wal_autocheckpoint{1000};
};

/**
 * @brief Interface for database access and transaction coordination (Unit of Work).
 */
class IDatabaseContext {
  public:
    virtual ~IDatabaseContext() = default;

    /**
     * @brief Begins a new transaction and returns a RAII guard.
     */
    virtual std::unique_ptr<ITransaction> begin_transaction() = 0;

    /**
     * @brief Provides direct access to the database for repository operations.
     */
    virtual SQLite::Database &get_db() = 0;

    /**
     * @brief Returns true if the current thread has an active transaction on this database.
     */
    virtual bool is_in_transaction() const = 0;

    /**
     * @brief Updates runtime SQLite PRAGMA settings to be propagated to all connections.
     * @return true if the implementation handles cross-thread propagation; false otherwise.
     */
    virtual bool set_runtime_settings(const DatabaseRuntimeSettings &settings) {
        (void)settings;
        return false;
    }

    /**
     * @brief Executes an action within a transaction.
     * Automatically commits if the action succeeds (or if tl::expected has_value()),
     * and rolls back if an exception is thrown or error returned.
     */
    template <typename Func>
    auto with_transaction(Func &&action) -> decltype(action()) {
        auto tx = begin_transaction();
        using ReturnType = decltype(action());
        if constexpr (std::is_same_v<ReturnType, void>) {
            action();
            tx->commit();
            return;
        } else {
            auto result = action();
            if constexpr (detail::is_expected_v<ReturnType>) {
                if (result.has_value()) {
                    tx->commit();
                }
            } else {
                tx->commit();
            }
            return result;
        }
    }
};

class SqliteDatabaseContext : public IDatabaseContext {
  public:
    static constexpr int kCurrentSchemaVersion = 1;

    explicit SqliteDatabaseContext(const std::string &db_path);

    std::unique_ptr<ITransaction> begin_transaction() override;
    SQLite::Database &get_db() override;
    bool is_in_transaction() const override;
    bool set_runtime_settings(const DatabaseRuntimeSettings &settings) override;

    /**
     * @brief Invalidates all thread-local SQLite connections globally and immediately
     *        closes connections held by the calling thread (for clean deinit/re-init).
     */
    static void invalidate_all_connections() noexcept;

  private:
    std::string m_db_path;
    uint64_t m_instance_id{0};
    mutable std::mutex m_settings_mutex;
    DatabaseRuntimeSettings m_runtime_settings;
    std::atomic<uint64_t> m_settings_generation{0};

    void init_schema();

    // Internal implementation of the transaction guard
    class SqliteTransaction : public ITransaction {
      public:
        SqliteTransaction(SQLite::Database &db, int &depth)
            : m_db(db), m_depth(depth) {
            if (m_depth == 0) {
                m_db.exec("BEGIN IMMEDIATE;");
            } else {
                m_savepoint_name = "sp_" + std::to_string(m_depth);
                m_db.exec("SAVEPOINT " + m_savepoint_name + ";");
            }
            m_depth++;
        }

        ~SqliteTransaction() {
            if (!m_active) return;
            if (!m_committed) {
                try {
                    if (m_savepoint_name.empty()) {
                        m_db.exec("ROLLBACK;");
                    } else {
                        m_db.exec("ROLLBACK TO SAVEPOINT " + m_savepoint_name + ";");
                        m_db.exec("RELEASE SAVEPOINT " + m_savepoint_name + ";");
                    }
                } catch (...) {
                    // Critical: Destructors must not throw.
                }
            }
            m_active = false;
            m_depth--;
        }

        void commit() override {
            if (!m_active || m_committed) return;
            if (m_savepoint_name.empty()) {
                m_db.exec("COMMIT;");
            } else {
                m_db.exec("RELEASE SAVEPOINT " + m_savepoint_name + ";");
            }
            m_committed = true;
            m_active = false;
            m_depth--;
        }

      private:
        SQLite::Database &m_db;
        int &m_depth;
        std::string m_savepoint_name;
        bool m_committed = false;
        bool m_active = true;
    };
};

} // namespace lyra
