// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include <iostream>
#include <stdexcept>
#include <string>

#include "handlers/command_registry.h"

using namespace lyra;

namespace {

bool check(bool cond, const std::string &msg) {
    if (!cond) {
        std::cerr << "FAILED: " << msg << "\n";
        return false;
    }
    return true;
}

} // namespace

int main() {
    CommandRegistry registry;
    bool ok = true;

    register_command(registry, "demo.echo", [](const json &p) { return json{{"origin", "first"}, {"input", p}}; });
    const json first_res = registry.at("demo.echo")(json{{"value", 7}});
    ok &= check(first_res.value("origin", "") == "first" && first_res["input"].value("value", 0) == 7,
                "initial registered handler should execute with provided params");

    bool threw_duplicate = false;
    std::string error_what;
    try {
        register_command(registry, "demo.echo", [](const json &) { return json{{"origin", "second"}}; });
    } catch (const std::logic_error &e) {
        threw_duplicate = true;
        error_what = e.what();
    }
    ok &= check(threw_duplicate, "duplicate command registration must throw std::logic_error");
    ok &= check(error_what.find("demo.echo") != std::string::npos,
                "duplicate registration error must identify command name: " + error_what);

    const json after_dup_res = registry.at("demo.echo")(json::object());
    ok &= check(after_dup_res.value("origin", "") == "first",
                "duplicate registration attempt must leave original handler intact");

    register_command(registry, "demo.other", [](const json &) { return json{{"origin", "other"}}; });
    ok &= check(registry.at("demo.other")(json::object()).value("origin", "") == "other",
                "distinct command registration should still succeed after duplicate rejection");

    if (!ok) {
        return 1;
    }
    std::cout << "ALL_TESTS_PASSED\n";
    return 0;
}
