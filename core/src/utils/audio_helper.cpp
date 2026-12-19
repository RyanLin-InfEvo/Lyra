/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "audio_helper.h"
#include "../models/audio.h"
#include "../services/image_service.h"
#include "process_runner.h"
#include "sha256.h"
#include "unicode_normalizer.h"
#include "uuid_generator.h"
#include <algorithm>
#include <array>
#include <cctype>
#include <charconv>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <limits>
#include <nlohmann/json.hpp>
#include <sstream>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#ifndef _WIN32
#include <cerrno>
#include <fcntl.h>
#include <unistd.h>
#endif

namespace lyra {
namespace utils {

namespace {

std::string_view trim_sv(std::string_view sv) noexcept {
    while (!sv.empty() && (sv.front() == ' ' || sv.front() == '\t' || sv.front() == '\r' || sv.front() == '\n')) {
        sv.remove_prefix(1);
    }
    while (!sv.empty() && (sv.back() == ' ' || sv.back() == '\t' || sv.back() == '\r' || sv.back() == '\n')) {
        sv.remove_suffix(1);
    }
    return sv;
}

std::optional<double> parse_strict_double(std::string_view raw) noexcept {
    const std::string_view sv = trim_sv(raw);
    if (sv.empty()) {
        return std::nullopt;
    }
    double val = 0.0;
    const auto [ptr, ec] = std::from_chars(sv.data(), sv.data() + sv.size(), val);
    if (ec != std::errc{} || ptr != sv.data() + sv.size() || !std::isfinite(val)) {
        return std::nullopt;
    }
    return val;
}

std::optional<int64_t> parse_strict_int64(std::string_view raw) noexcept {
    const std::string_view sv = trim_sv(raw);
    if (sv.empty()) {
        return std::nullopt;
    }
    int64_t val = 0;
    const auto [ptr, ec] = std::from_chars(sv.data(), sv.data() + sv.size(), val);
    if (ec != std::errc{} || ptr != sv.data() + sv.size()) {
        return std::nullopt;
    }
    return val;
}

std::optional<double> get_json_double(const nlohmann::json &j, const std::string &key) {
    if (!j.is_object() || !j.contains(key) || j[key].is_null()) {
        return std::nullopt;
    }
    if (j[key].is_number()) {
        const double val = j[key].get<double>();
        return std::isfinite(val) ? std::optional<double>(val) : std::nullopt;
    }
    if (j[key].is_string()) {
        return parse_strict_double(j[key].get_ref<const std::string &>());
    }
    return std::nullopt;
}

std::optional<int64_t> get_json_int64(const nlohmann::json &j, const std::string &key) {
    if (!j.is_object() || !j.contains(key) || j[key].is_null()) {
        return std::nullopt;
    }
    const auto &v = j[key];
    if (v.is_number_unsigned()) {
        const uint64_t u = v.get<uint64_t>();
        if (u > static_cast<uint64_t>(std::numeric_limits<int64_t>::max())) {
            return std::nullopt;
        }
        return static_cast<int64_t>(u);
    }
    if (v.is_number_integer()) {
        return v.get<int64_t>();
    }
    if (v.is_number_float()) {
        const double val = v.get<double>();
        constexpr double kMinI64 = -9223372036854775808.0;         // -2^63 (exact in IEEE 754)
        constexpr double kMaxI64Exclusive = 9223372036854775808.0; // 2^63 (exact in IEEE 754)
        if (!std::isfinite(val) || val < kMinI64 || val >= kMaxI64Exclusive) {
            return std::nullopt;
        }
        return static_cast<int64_t>(val);
    }
    if (v.is_string()) {
        return parse_strict_int64(v.get_ref<const std::string &>());
    }
    return std::nullopt;
}

std::optional<int> get_json_int(const nlohmann::json &j, const std::string &key) {
    auto val = get_json_int64(j, key);
    if (!val.has_value()) {
        return std::nullopt;
    }
    if (*val < std::numeric_limits<int>::min() || *val > std::numeric_limits<int>::max()) {
        return std::nullopt;
    }
    return static_cast<int>(*val);
}

int bit_depth_from_sample_fmt(std::string_view sample_fmt) {
    if (sample_fmt == "u8" || sample_fmt == "u8p") return 8;
    if (sample_fmt == "s16" || sample_fmt == "s16p") return 16;
    if (sample_fmt == "s24" || sample_fmt == "s24p") return 24;
    if (sample_fmt == "s32" || sample_fmt == "s32p") return 32;
    if (sample_fmt == "flt" || sample_fmt == "fltp") return 32;
    if (sample_fmt == "dbl" || sample_fmt == "dblp" ||
        sample_fmt == "s64" || sample_fmt == "s64p") return 64;
    return 0;
}

std::optional<std::string> get_json_string(const nlohmann::json &j, const std::string &key) {
    if (!j.is_object() || !j.contains(key) || j[key].is_null()) {
        return std::nullopt;
    }
    if (j[key].is_string()) {
        return j[key].get<std::string>();
    }
    return std::nullopt;
}

std::optional<std::string> get_tag_case_insensitive(const nlohmann::json &tags_obj, const std::string &target_key) {
    if (!tags_obj.is_object()) {
        return std::nullopt;
    }
    for (auto it = tags_obj.begin(); it != tags_obj.end(); ++it) {
        std::string key = it.key();
        std::transform(key.begin(), key.end(), key.begin(), [](unsigned char c) {
            return std::tolower(c);
        });
        if (key == target_key) {
            if (it.value().is_string()) {
                return it.value().get<std::string>();
            } else if (it.value().is_number()) {
                return it.value().dump();
            }
        }
    }
    return std::nullopt;
}

bool contains_nul(std::string_view sv) noexcept {
    return sv.find('\0') != std::string_view::npos;
}

std::string_view truncate_utf8_bytes(std::string_view s, size_t max_bytes) {
    if (s.size() <= max_bytes) {
        return s;
    }
    size_t end = max_bytes;
    while (end > 0 && (static_cast<unsigned char>(s[end]) & 0xC0u) == 0x80u) {
        --end;
    }
    return s.substr(0, end);
}

std::string sanitize_tag_value(std::string_view value, std::optional<size_t> max_bytes = std::nullopt) {
    if (value.find('\0') == std::string_view::npos) {
        std::string trimmed = trim_unicode_whitespace(value);
        if (trimmed.empty()) {
            return {};
        }
        if (max_bytes.has_value() && trimmed.size() > *max_bytes) {
            trimmed = trim_unicode_whitespace(truncate_utf8_bytes(trimmed, *max_bytes));
        }
        return trimmed;
    }

    std::string joined;
    joined.reserve(max_bytes.has_value() ? std::min(value.size(), *max_bytes) : value.size());
    size_t start = 0;
    while (start <= value.size()) {
        size_t end = value.find('\0', start);
        if (end == std::string_view::npos) {
            end = value.size();
        }
        std::string segment = trim_unicode_whitespace(value.substr(start, end - start));
        if (!segment.empty()) {
            if (!joined.empty()) {
                joined += "; ";
            }
            joined += segment;
            if (max_bytes.has_value() && joined.size() > *max_bytes) {
                break;
            }
        }
        if (end >= value.size()) {
            break;
        }
        start = end + 1;
    }
    if (max_bytes.has_value() && joined.size() > *max_bytes) {
        joined = trim_unicode_whitespace(truncate_utf8_bytes(joined, *max_bytes));
    }
    return joined;
}

std::optional<std::string> get_tag(const nlohmann::json &json_data,
                                   const nlohmann::json *primary_audio_stream,
                                   const std::string &tag_name) {
    // 1. Search Format tags
    if (json_data.contains("format") && json_data["format"].is_object()) {
        const auto &fmt = json_data["format"];
        if (fmt.contains("tags") && fmt["tags"].is_object()) {
            if (auto val = get_tag_case_insensitive(fmt["tags"], tag_name); val) {
                std::string sanitized = sanitize_tag_value(*val);
                if (!sanitized.empty()) {
                    return sanitized;
                }
            }
        }
    }
    // 2. Search Stream tags (primary audio stream only)
    if (primary_audio_stream != nullptr &&
        primary_audio_stream->contains("tags") &&
        primary_audio_stream->at("tags").is_object()) {
        if (auto val = get_tag_case_insensitive(primary_audio_stream->at("tags"), tag_name); val) {
            std::string sanitized = sanitize_tag_value(*val);
            if (!sanitized.empty()) {
                return sanitized;
            }
        }
    }
    return std::nullopt;
}

bool is_ascii_alpha(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

std::string to_ascii_lower(std::string_view s) {
    std::string out(s);
    for (char &c : out) {
        if (c >= 'A' && c <= 'Z') {
            c = static_cast<char>(c - 'A' + 'a');
        }
    }
    return out;
}

std::string to_ascii_upper(std::string_view s) {
    std::string out(s);
    for (char &c : out) {
        if (c >= 'a' && c <= 'z') {
            c = static_cast<char>(c - 'a' + 'A');
        }
    }
    return out;
}

std::string trim_ascii(std::string_view s) {
    size_t start = s.find_first_not_of(" \t\r\n");
    if (start == std::string_view::npos) {
        return "";
    }
    size_t end = s.find_last_not_of(" \t\r\n");
    return std::string(s.substr(start, end - start + 1));
}

bool is_all_ascii_alpha(std::string_view s) {
    if (s.empty()) return false;
    for (char c : s) {
        if (!is_ascii_alpha(c)) return false;
    }
    return true;
}

// Sorted ISO 639-1 (183), ISO 639-2/3 + Sinitic (512; excludes und/xxx/zxx), and ISO 15924 (226)
// allowlists derived from iso-codes 4.20.1 so metadata hyphens (e.g., "web-link", "eng-live") are not
// misparsed as language tags.
constexpr std::array<std::string_view, 183> ISO_639_1_CODES = {
    "aa", "ab", "ae", "af", "ak", "am", "an", "ar", "as", "av", "ay", "az", "ba", "be", "bg", "bi",
    "bm", "bn", "bo", "br", "bs", "ca", "ce", "ch", "co", "cr", "cs", "cu", "cv", "cy", "da", "de",
    "dv", "dz", "ee", "el", "en", "eo", "es", "et", "eu", "fa", "ff", "fi", "fj", "fo", "fr", "fy",
    "ga", "gd", "gl", "gn", "gu", "gv", "ha", "he", "hi", "ho", "hr", "ht", "hu", "hy", "hz", "ia",
    "id", "ie", "ig", "ii", "ik", "io", "is", "it", "iu", "ja", "jv", "ka", "kg", "ki", "kj", "kk",
    "kl", "km", "kn", "ko", "kr", "ks", "ku", "kv", "kw", "ky", "la", "lb", "lg", "li", "ln", "lo",
    "lt", "lu", "lv", "mg", "mh", "mi", "mk", "ml", "mn", "mr", "ms", "mt", "my", "na", "nb", "nd",
    "ne", "ng", "nl", "nn", "no", "nr", "nv", "ny", "oc", "oj", "om", "or", "os", "pa", "pi", "pl",
    "ps", "pt", "qu", "rm", "rn", "ro", "ru", "rw", "sa", "sc", "sd", "se", "sg", "si", "sk", "sl",
    "sm", "sn", "so", "sq", "sr", "ss", "st", "su", "sv", "sw", "ta", "te", "tg", "th", "ti", "tk",
    "tl", "tn", "to", "tr", "ts", "tt", "tw", "ty", "ug", "uk", "ur", "uz", "ve", "vi", "vo", "wa",
    "wo", "xh", "yi", "yo", "za", "zh", "zu"};

constexpr std::array<std::string_view, 512> ISO_639_2_3_CODES = {
    "aar", "abk", "ace", "ach", "ada", "ady", "afa", "afh", "afr", "ain", "aka", "akk", "alb", "ale",
    "alg", "alt", "amh", "ang", "anp", "apa", "ara", "arc", "arg", "arm", "arn", "arp", "art", "arw",
    "asm", "ast", "ath", "aus", "ava", "ave", "awa", "aym", "aze", "bad", "bai", "bak", "bal", "bam",
    "ban", "baq", "bas", "bat", "bej", "bel", "bem", "ben", "ber", "bho", "bih", "bik", "bin", "bis",
    "bla", "bnt", "bod", "bos", "bra", "bre", "btk", "bua", "bug", "bul", "bur", "byn", "cad", "cai",
    "car", "cat", "cau", "ceb", "cel", "ces", "cha", "chb", "che", "chg", "chi", "chk", "chm", "chn",
    "cho", "chp", "chr", "chu", "chv", "chy", "cmc", "cmn", "cnr", "cop", "cor", "cos", "cpe", "cpf",
    "cpp", "cre", "crh", "crp", "csb", "cus", "cym", "cze", "dak", "dan", "dar", "day", "del", "den",
    "deu", "dgr", "din", "div", "doi", "dra", "dsb", "dua", "dum", "dut", "dyu", "dzo", "efi", "egy",
    "eka", "ell", "elx", "eng", "enm", "epo", "est", "eus", "ewe", "ewo", "fan", "fao", "fas", "fat",
    "fij", "fil", "fin", "fiu", "fon", "fra", "fre", "frm", "fro", "frr", "frs", "fry", "ful", "fur",
    "gaa", "gan", "gay", "gba", "gem", "geo", "ger", "gez", "gil", "gla", "gle", "glg", "glv", "gmh",
    "goh", "gon", "gor", "got", "grb", "grc", "gre", "grn", "gsw", "guj", "gwi", "hai", "hak", "hat",
    "hau", "haw", "heb", "her", "hil", "him", "hin", "hit", "hmn", "hmo", "hrv", "hsb", "hsn", "hun",
    "hup", "hye", "iba", "ibo", "ice", "ido", "iii", "ijo", "iku", "ile", "ilo", "ina", "inc", "ind",
    "ine", "inh", "ipk", "ira", "iro", "isl", "ita", "jav", "jbo", "jpn", "jpr", "jrb", "kaa", "kab",
    "kac", "kal", "kam", "kan", "kar", "kas", "kat", "kau", "kaw", "kaz", "kbd", "kha", "khi", "khm",
    "kho", "kik", "kin", "kir", "kmb", "kok", "kom", "kon", "kor", "kos", "kpe", "krc", "krl", "kro",
    "kru", "kua", "kum", "kur", "kut", "lad", "lah", "lam", "lao", "lat", "lav", "lez", "lim", "lin",
    "lit", "lol", "loz", "ltz", "lua", "lub", "lug", "lui", "lun", "luo", "lus", "lzh", "mac", "mad",
    "mag", "mah", "mai", "mak", "mal", "man", "mao", "map", "mar", "mas", "may", "mdf", "mdr", "men",
    "mga", "mic", "min", "mis", "mkd", "mkh", "mlg", "mlt", "mnc", "mni", "mno", "moh", "mon", "mos",
    "mri", "msa", "mul", "mun", "mus", "mwl", "mwr", "mya", "myn", "myv", "nah", "nai", "nan", "nap",
    "nau", "nav", "nbl", "nde", "ndo", "nds", "nep", "new", "nia", "nic", "niu", "nld", "nno", "nob",
    "nog", "non", "nor", "nqo", "nso", "nub", "nwc", "nya", "nym", "nyn", "nyo", "nzi", "oci", "oji",
    "ori", "orm", "osa", "oss", "ota", "oto", "paa", "pag", "pal", "pam", "pan", "pap", "pau", "peo",
    "per", "phi", "phn", "pli", "pol", "pon", "por", "pra", "pro", "pus", "que", "raj", "rap", "rar",
    "roa", "roh", "rom", "ron", "rum", "run", "rup", "rus", "sad", "sag", "sah", "sai", "sal", "sam",
    "san", "sas", "sat", "scn", "sco", "sel", "sem", "sga", "sgn", "shn", "sid", "sin", "sio", "sit",
    "sla", "slk", "slo", "slv", "sma", "sme", "smi", "smj", "smn", "smo", "sms", "sna", "snd", "snk",
    "sog", "som", "son", "sot", "spa", "sqi", "srd", "srn", "srp", "srr", "ssa", "ssw", "suk", "sun",
    "sus", "sux", "swa", "swe", "syc", "syr", "tah", "tai", "tam", "tat", "tel", "tem", "ter", "tet",
    "tgk", "tgl", "tha", "tib", "tig", "tir", "tiv", "tkl", "tlh", "tli", "tmh", "tog", "ton", "tpi",
    "tsi", "tsn", "tso", "tuk", "tum", "tup", "tur", "tut", "tvl", "twi", "tyv", "udm", "uga", "uig",
    "ukr", "umb", "urd", "uzb", "vai", "ven", "vie", "vol", "vot", "wak", "wal", "war", "was", "wel",
    "wen", "wln", "wol", "wuu", "xal", "xho", "yao", "yap", "yid", "yor", "ypk", "yue", "zap", "zbl",
    "zen", "zgh", "zha", "zho", "znd", "zul", "zun", "zza"};

constexpr std::array<std::string_view, 226> ISO_15924_SCRIPTS = {
    "adlm", "afak", "aghb", "ahom", "arab", "aran", "armi", "armn", "avst", "bali", "bamu", "bass",
    "batk", "beng", "berf", "bhks", "blis", "bopo", "brah", "brai", "bugi", "buhd", "cakm", "cans",
    "cari", "cham", "cher", "chis", "chrs", "cirt", "copt", "cpmn", "cprt", "cyrl", "cyrs", "deva",
    "diak", "dogr", "dsrt", "dupl", "egyd", "egyh", "egyp", "elba", "elym", "ethi", "gara", "geok",
    "geor", "glag", "gong", "gonm", "goth", "gran", "grek", "gujr", "gukh", "guru", "hanb", "hang",
    "hani", "hano", "hans", "hant", "hatr", "hebr", "hira", "hluw", "hmng", "hmnp", "hntl", "hrkt",
    "hung", "inds", "ital", "jamo", "java", "jpan", "jurc", "kali", "kana", "kawi", "khar", "khmr",
    "khoj", "kitl", "kits", "knda", "kore", "kpel", "krai", "kthi", "lana", "laoo", "latf", "latg",
    "latn", "leke", "lepc", "limb", "lina", "linb", "lisu", "loma", "lyci", "lydi", "mahj", "maka",
    "mand", "mani", "marc", "maya", "medf", "mend", "merc", "mero", "mlym", "modi", "mong", "moon",
    "mroo", "mtei", "mult", "mymr", "nagm", "nand", "narb", "nbat", "newa", "nkdb", "nkgb", "nkoo",
    "nshu", "ogam", "olck", "onao", "orkh", "orya", "osge", "osma", "ougr", "palm", "pauc", "pcun",
    "pelm", "perm", "phag", "phli", "phlp", "phlv", "phnx", "piqd", "plrd", "prti", "psin", "qaaa",
    "qabx", "ranj", "rjng", "rohg", "roro", "runr", "samr", "sara", "sarb", "saur", "seal", "sgnw",
    "shaw", "shrd", "shui", "sidd", "sidt", "sind", "sinh", "sogd", "sogo", "sora", "soyo", "sund",
    "sunu", "sylo", "syrc", "syre", "syrj", "syrn", "tagb", "takr", "tale", "talu", "taml", "tang",
    "tavt", "tayo", "telu", "teng", "tfng", "tglg", "thaa", "thai", "tibt", "tirh", "tnsa", "todr",
    "tols", "toto", "tutg", "ugar", "vaii", "visp", "vith", "wara", "wcho", "wole", "xpeo", "xsux",
    "yezi", "yiii", "zanb", "zinh", "zmth", "zsye", "zsym", "zxxx", "zyyy", "zzzz"};

constexpr std::array<std::string_view, 249> ISO_3166_1_REGIONS = {
    "ad", "ae", "af", "ag", "ai", "al", "am", "ao", "aq", "ar", "as", "at", "au", "aw", "ax", "az",
    "ba", "bb", "bd", "be", "bf", "bg", "bh", "bi", "bj", "bl", "bm", "bn", "bo", "bq", "br", "bs",
    "bt", "bv", "bw", "by", "bz", "ca", "cc", "cd", "cf", "cg", "ch", "ci", "ck", "cl", "cm", "cn",
    "co", "cr", "cu", "cv", "cw", "cx", "cy", "cz", "de", "dj", "dk", "dm", "do", "dz", "ec", "ee",
    "eg", "eh", "er", "es", "et", "fi", "fj", "fk", "fm", "fo", "fr", "ga", "gb", "gd", "ge", "gf",
    "gg", "gh", "gi", "gl", "gm", "gn", "gp", "gq", "gr", "gs", "gt", "gu", "gw", "gy", "hk", "hm",
    "hn", "hr", "ht", "hu", "id", "ie", "il", "im", "in", "io", "iq", "ir", "is", "it", "je", "jm",
    "jo", "jp", "ke", "kg", "kh", "ki", "km", "kn", "kp", "kr", "kw", "ky", "kz", "la", "lb", "lc",
    "li", "lk", "lr", "ls", "lt", "lu", "lv", "ly", "ma", "mc", "md", "me", "mf", "mg", "mh", "mk",
    "ml", "mm", "mn", "mo", "mp", "mq", "mr", "ms", "mt", "mu", "mv", "mw", "mx", "my", "mz", "na",
    "nc", "ne", "nf", "ng", "ni", "nl", "no", "np", "nr", "nu", "nz", "om", "pa", "pe", "pf", "pg",
    "ph", "pk", "pl", "pm", "pn", "pr", "ps", "pt", "pw", "py", "qa", "re", "ro", "rs", "ru", "rw",
    "sa", "sb", "sc", "sd", "se", "sg", "sh", "si", "sj", "sk", "sl", "sm", "sn", "so", "sr", "ss",
    "st", "sv", "sx", "sy", "sz", "tc", "td", "tf", "tg", "th", "tj", "tk", "tl", "tm", "tn", "to",
    "tr", "tt", "tv", "tw", "tz", "ua", "ug", "um", "us", "uy", "uz", "va", "vc", "ve", "vg", "vi",
    "vn", "vu", "wf", "ws", "ye", "yt", "za", "zm", "zw"};

constexpr std::array<std::string_view, 31> UN_M49_REGIONS = {
    "001", "002", "003", "005", "009", "011", "013", "014", "015", "017", "018", "019", "021", "029", "030", "034",
    "035", "039", "053", "054", "057", "061", "142", "143", "145", "150", "151", "154", "155", "202", "419"};

constexpr std::array<std::string_view, 8> ZH_EXTLANG_CODES = {
    "cmn", "gan", "hak", "hsn", "lzh", "nan", "wuu", "yue"};

constexpr std::array<std::string_view, 7> BCP47_LYRICS_VARIANTS = {
    "alalc97", "hepburn", "jyutping", "pehoeji", "pinyin", "tailo", "wadegile"};

template <size_t N>
constexpr bool is_strictly_sorted(const std::array<std::string_view, N> &arr) {
    for (size_t i = 1; i < N; ++i) {
        if (!(arr[i - 1] < arr[i])) return false;
    }
    return true;
}

static_assert(is_strictly_sorted(ISO_639_1_CODES), "ISO_639_1_CODES must be strictly sorted");
static_assert(is_strictly_sorted(ISO_639_2_3_CODES), "ISO_639_2_3_CODES must be strictly sorted");
static_assert(is_strictly_sorted(ISO_15924_SCRIPTS), "ISO_15924_SCRIPTS must be strictly sorted");
static_assert(is_strictly_sorted(ISO_3166_1_REGIONS), "ISO_3166_1_REGIONS must be strictly sorted");
static_assert(is_strictly_sorted(UN_M49_REGIONS), "UN_M49_REGIONS must be strictly sorted");
static_assert(is_strictly_sorted(ZH_EXTLANG_CODES), "ZH_EXTLANG_CODES must be strictly sorted");
static_assert(is_strictly_sorted(BCP47_LYRICS_VARIANTS), "BCP47_LYRICS_VARIANTS must be strictly sorted");

bool is_iso639_1(std::string_view code) {
    return std::binary_search(ISO_639_1_CODES.begin(), ISO_639_1_CODES.end(), code);
}

bool is_iso639_2_or_3(std::string_view code) {
    return std::binary_search(ISO_639_2_3_CODES.begin(), ISO_639_2_3_CODES.end(), code);
}

bool is_iso15924_script(std::string_view code) {
    return std::binary_search(ISO_15924_SCRIPTS.begin(), ISO_15924_SCRIPTS.end(), code);
}

bool is_iso3166_1_region(std::string_view code) {
    return std::binary_search(ISO_3166_1_REGIONS.begin(), ISO_3166_1_REGIONS.end(), code);
}

bool is_un_m49_region(std::string_view code) {
    return std::binary_search(UN_M49_REGIONS.begin(), UN_M49_REGIONS.end(), code);
}

bool is_zh_extlang(std::string_view code) {
    return std::binary_search(ZH_EXTLANG_CODES.begin(), ZH_EXTLANG_CODES.end(), code);
}

bool is_bcp47_lyrics_variant(std::string_view code) {
    return std::binary_search(BCP47_LYRICS_VARIANTS.begin(), BCP47_LYRICS_VARIANTS.end(), code);
}

std::optional<std::string> parse_strict_bcp47(std::string_view tag_part) {
    if (tag_part.empty()) {
        return std::nullopt;
    }

    std::vector<std::string_view> tokens;
    size_t start = 0;
    while (start <= tag_part.size()) {
        size_t sep = tag_part.find('-', start);
        if (sep == std::string_view::npos) {
            tokens.push_back(tag_part.substr(start));
            break;
        }
        tokens.push_back(tag_part.substr(start, sep - start));
        start = sep + 1;
    }

    if (tokens.empty()) {
        return std::nullopt;
    }
    for (std::string_view tok : tokens) {
        if (tok.empty()) {
            return std::nullopt;
        }
    }

    const std::string_view primary = tokens[0];
    if (tokens.size() == 1 && (primary == "und" || primary == "xxx")) {
        return std::string("");
    }

    const bool valid_primary = (primary.size() == 2 && is_iso639_1(primary)) ||
                               (primary.size() == 3 && is_iso639_2_or_3(primary));
    if (!valid_primary) {
        return std::nullopt;
    }
    if (tokens.size() == 1) {
        return std::string(primary);
    }

    bool saw_extlang = false;
    bool saw_script = false;
    bool saw_region = false;
    bool saw_variant = false;
    std::string canonical(primary);
    for (size_t i = 1; i < tokens.size(); ++i) {
        const std::string_view tok = tokens[i];
        if (!saw_extlang && !saw_script && !saw_region && !saw_variant &&
            primary == "zh" && tok.size() == 3 && is_zh_extlang(tok)) {
            saw_extlang = true;
            canonical += "-";
            canonical += tok;
        } else if (!saw_script && !saw_region && !saw_variant &&
                   tok.size() == 4 && is_all_ascii_alpha(tok) && is_iso15924_script(tok)) {
            saw_script = true;
            std::string script(tok);
            script[0] = static_cast<char>(script[0] - 'a' + 'A');
            canonical += "-" + script;
        } else if (!saw_region && !saw_variant &&
                   ((tok.size() == 2 && is_iso3166_1_region(tok)) ||
                    (tok.size() == 3 && is_un_m49_region(tok)))) {
            saw_region = true;
            canonical += "-";
            canonical += is_all_ascii_alpha(tok) ? to_ascii_upper(tok) : std::string(tok);
        } else if (!saw_variant && is_bcp47_lyrics_variant(tok)) {
            saw_variant = true;
            canonical += "-";
            canonical += tok;
        } else {
            return std::nullopt;
        }
    }

    return canonical;
}

std::optional<std::string> parse_lyrics_tag_language(std::string_view raw_suffix, bool allow_uslt_fallback) {
    // 1. FFmpeg USLT with NUL/space-only language and empty description -> "lyrics-" / "lyrics-   "
    if (trim_ascii(raw_suffix).empty()) {
        return allow_uslt_fallback ? std::optional<std::string>("") : std::nullopt;
    }

    const std::string lower_raw = to_ascii_lower(raw_suffix);
    const std::string trimmed = trim_ascii(lower_raw);

    // 2. Strict BCP-47 across whole tag suffix (Vorbis/MP4, e.g., "zh-tw", "cmn-hant-tw", "eng", "und", "xxx")
    if (auto bcp47 = parse_strict_bcp47(trimmed); bcp47.has_value()) {
        return bcp47;
    }

    // 3. Real FFmpeg ID3v2 USLT format: "lyrics-<desc>-<lang>" (or "lyrics-<desc>-" / "lyrics-<desc>-   ")
    if (allow_uslt_fallback) {
        if (const size_t last_dash = lower_raw.rfind('-'); last_dash != std::string::npos && last_dash > 0) {
            const std::string_view tail_raw(lower_raw.data() + last_dash + 1, lower_raw.size() - last_dash - 1);
            const std::string tail = trim_ascii(tail_raw);
            if (tail.empty() || tail == "xxx" || tail == "und") {
                return std::string("");
            }
            if (tail == "zxx") {
                return std::nullopt;
            }
            if ((tail.size() == 3 && is_all_ascii_alpha(tail) && is_iso639_2_or_3(tail)) ||
                (tail.size() == 2 && is_all_ascii_alpha(tail) && is_iso639_1(tail))) {
                return tail;
            }
        }
    }

    // 4. Colon description fallback (e.g., "lyrics-en:us")
    if (const size_t colon = trimmed.find(':'); colon != std::string::npos) {
        const std::string prefix = trim_ascii(std::string_view(trimmed).substr(0, colon));
        if (auto bcp47 = parse_strict_bcp47(prefix); bcp47.has_value()) {
            return bcp47;
        }
    }

    return std::nullopt;
}

bool is_id3_container_format(std::string_view format_name) {
    static constexpr const char *ID3_FORMATS[] = {
        "aac", "aiff", "dsf", "mp3", "mpc", "mpc8", "tta", "wav"};
    size_t start = 0;
    while (start <= format_name.size()) {
        size_t sep = format_name.find(',', start);
        const std::string_view raw_tok = (sep == std::string_view::npos)
                                             ? format_name.substr(start)
                                             : format_name.substr(start, sep - start);
        const std::string tok = to_ascii_lower(trim_ascii(raw_tok));
        for (const char *id3_fmt : ID3_FORMATS) {
            if (tok == id3_fmt) {
                return true;
            }
        }
        if (sep == std::string_view::npos) {
            break;
        }
        start = sep + 1;
    }
    return false;
}

void collect_lyrics_from_tags_obj(
    const nlohmann::json &tags_obj,
    std::vector<EmbeddedLyricsTag> &out,
    bool container_supports_id3_uslt) {
    if (!tags_obj.is_object()) {
        return;
    }

    static constexpr const char *PREFIXES[] = {
        "lyrics-",
        "lyrics:",
        "unsyncedlyrics-",
        "unsyncedlyrics:",
        "syncedlyrics-",
        "syncedlyrics:",
    };

    for (auto it = tags_obj.begin(); it != tags_obj.end(); ++it) {
        if (!it.value().is_string()) {
            continue;
        }
        const std::string &val = it.value().get_ref<const std::string &>();
        std::string_view val_view(val);
        if (val_view.size() >= 3 &&
            static_cast<unsigned char>(val_view[0]) == 0xEF &&
            static_cast<unsigned char>(val_view[1]) == 0xBB &&
            static_cast<unsigned char>(val_view[2]) == 0xBF) {
            val_view.remove_prefix(3);
        }
        if (val_view.find_first_not_of(" \t\r\n") == std::string_view::npos) {
            continue;
        }

        const std::string key = to_ascii_lower(it.key());
        std::optional<std::string> language;

        if (key == "lyrics" || key == "unsyncedlyrics" || key == "syncedlyrics") {
            language = "";
        } else {
            for (const char *prefix : PREFIXES) {
                const std::string_view pfx(prefix);
                const bool allow_uslt_fallback = container_supports_id3_uslt && (pfx == "lyrics-");
                const bool matches_prefix =
                    (allow_uslt_fallback ? key.size() >= pfx.size() : key.size() > pfx.size()) &&
                    key.compare(0, pfx.size(), pfx) == 0;
                if (matches_prefix) {
                    language = parse_lyrics_tag_language(std::string_view(key).substr(pfx.size()), allow_uslt_fallback);
                    break;
                }
            }
        }

        if (!language.has_value()) {
            continue;
        }

        bool duplicate = false;
        for (const auto &existing : out) {
            if (existing.language == *language && existing.content == val) {
                duplicate = true;
                break;
            }
        }
        if (!duplicate) {
            out.push_back(EmbeddedLyricsTag{val, *language});
        }
    }
}

std::vector<EmbeddedLyricsTag> extract_embedded_lyrics(
    const nlohmann::json &json_data,
    const nlohmann::json *primary_audio_stream) {
    std::vector<EmbeddedLyricsTag> lyrics;
    if (json_data.contains("format") && json_data["format"].is_object()) {
        const auto &fmt = json_data["format"];
        auto format_name = get_json_string(fmt, "format_name");
        const bool container_supports_id3_uslt = format_name.has_value() && is_id3_container_format(*format_name);
        if (fmt.contains("tags") && fmt["tags"].is_object()) {
            collect_lyrics_from_tags_obj(fmt["tags"], lyrics, container_supports_id3_uslt);
        }
    }
    if (primary_audio_stream != nullptr &&
        primary_audio_stream->is_object() &&
        primary_audio_stream->contains("tags") &&
        (*primary_audio_stream)["tags"].is_object()) {
        collect_lyrics_from_tags_obj((*primary_audio_stream)["tags"], lyrics, false);
    }
    return lyrics;
}

std::string to_ffmpeg_file_input(const std::string &filepath) {
    return "file:" + filepath;
}

tl::expected<std::vector<std::string>, std::string> build_cover_art_ffmpeg_args(
    const std::string &filepath,
    const MediaMetadata &meta) {
    const std::string file_input = to_ffmpeg_file_input(filepath);
    if (meta.has_cover_art) {
        if (meta.cover_stream_index.has_value() && *meta.cover_stream_index >= 0) {
            return std::vector<std::string>{
                "ffmpeg", "-v", "error", "-protocol_whitelist", "file",
                "-i", file_input, "-map", "0:" + std::to_string(*meta.cover_stream_index),
                "-an", "-frames:v", "1", "-c:v", "copy", "-f", "image2pipe", "-"};
        }
        return std::vector<std::string>{
            "ffmpeg", "-v", "error", "-protocol_whitelist", "file",
            "-i", file_input, "-an", "-frames:v", "1", "-c:v", "copy", "-f", "image2pipe", "-"};
    }
    if (meta.video_stream_index.has_value() ||
        (meta.video_width.has_value() && meta.video_height.has_value())) {
        const std::string seek_str = (meta.duration > 2.0) ? "2.000000" : "0.000000";
        const std::string stream_map =
            (meta.video_stream_index.has_value() && *meta.video_stream_index >= 0)
                ? ("0:" + std::to_string(*meta.video_stream_index))
                : "0:v:0";
        return std::vector<std::string>{
            "ffmpeg", "-v", "error", "-protocol_whitelist", "file",
            "-ss", seek_str, "-i", file_input, "-map", stream_map,
            "-an", "-vframes", "1", "-f", "image2pipe", "-"};
    }
    return tl::unexpected("No cover art or video stream found");
}

tl::expected<void, std::string> validate_cover_art_precheck(const MediaMetadata &meta) {
    if (meta.has_cover_art) {
        if ((meta.cover_width.has_value() &&
             (*meta.cover_width <= 0 || *meta.cover_width > ImageService::MAX_IMAGE_DIMENSION)) ||
            (meta.cover_height.has_value() &&
             (*meta.cover_height <= 0 || *meta.cover_height > ImageService::MAX_IMAGE_DIMENSION))) {
            return tl::unexpected("Embedded cover art has invalid or oversized dimensions");
        }
        if (meta.cover_width.has_value() && meta.cover_height.has_value() &&
            !ImageService::is_valid_dimensions(*meta.cover_width, *meta.cover_height)) {
            return tl::unexpected("Embedded cover art has invalid or oversized dimensions");
        }
        return {};
    }
    if (!meta.video_stream_index.has_value() &&
        !meta.video_width.has_value() &&
        !meta.video_height.has_value()) {
        return tl::unexpected("No cover art or video stream found");
    }
    if (!meta.video_width.has_value() || !meta.video_height.has_value() ||
        !ImageService::is_valid_dimensions(*meta.video_width, *meta.video_height)) {
        return tl::unexpected("Video stream has invalid or oversized dimensions");
    }
    return {};
}

bool validate_image_file_dimensions(const std::filesystem::path &path) {
    if (contains_nul(path.string())) {
        return false;
    }
    std::ifstream in(path, std::ios::binary);
    if (!in.is_open()) {
        return false;
    }
    std::vector<uint8_t> header(512, 0);
    in.read(reinterpret_cast<char *>(header.data()), static_cast<std::streamsize>(header.size()));
    header.resize(static_cast<size_t>(in.gcount()));
    in.close();
    if (header.empty()) {
        return false;
    }
    const auto fmt = ImageService::detect_format_from_bytes(header);
    if (!fmt.has_value()) {
        return false;
    }
    const auto [w, h] = ImageService::parse_dimensions(path, fmt->mime_type);
    return ImageService::is_valid_dimensions(w, h);
}

bool validate_image_buffer_dimensions(const std::vector<uint8_t> &buffer) {
    if (buffer.empty()) {
        return false;
    }
    std::error_code ec;
    const std::filesystem::path tmp_dir = std::filesystem::temp_directory_path(ec);
    if (ec || tmp_dir.empty()) {
        return false;
    }
    const std::filesystem::path tmp_path =
        tmp_dir / ("lyra_cover_dim_check_" + UuidGenerator::generate_v4() + ".img");
    struct TempFileGuard {
        std::filesystem::path p;
        bool active = false;
        ~TempFileGuard() noexcept {
            if (!active) return;
            std::error_code remove_ec;
            std::filesystem::remove(p, remove_ec);
        }
    } guard{tmp_path};

    {
#ifndef _WIN32
        int fd = -1;
        do {
            fd = ::open(tmp_path.c_str(), O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0600);
        } while (fd == -1 && errno == EINTR);
        if (fd == -1) {
            return false;
        }
        guard.active = true;
        const uint8_t *ptr = buffer.data();
        size_t remaining = buffer.size();
        bool write_ok = true;
        while (remaining > 0) {
            const ssize_t written = ::write(fd, ptr, remaining);
            if (written <= 0) {
                if (written < 0 && errno == EINTR) {
                    continue;
                }
                write_ok = false;
                break;
            }
            ptr += static_cast<size_t>(written);
            remaining -= static_cast<size_t>(written);
        }
        if (::close(fd) != 0) {
            write_ok = false;
        }
        if (!write_ok) {
            return false;
        }
#else
        std::ofstream out(tmp_path, std::ios::binary | std::ios::trunc);
        if (!out.is_open()) {
            return false;
        }
        guard.active = true;
        out.write(reinterpret_cast<const char *>(buffer.data()), static_cast<std::streamsize>(buffer.size()));
        out.flush();
        if (!out.good()) {
            return false;
        }
#endif
    }

    const auto fmt = ImageService::detect_format_from_bytes(buffer);
    if (!fmt.has_value()) {
        return false;
    }
    const auto [w, h] = ImageService::parse_dimensions(tmp_path, fmt->mime_type);
    return ImageService::is_valid_dimensions(w, h);
}

} // namespace

namespace {

// Select the primary audio stream index matching extract_metadata():
// prefer first audio stream with disposition.default == 1, falling back to first audio stream.
tl::expected<std::optional<int>, std::string> probe_primary_audio_stream_index(const std::string &filepath) {
    std::string json_str;
    auto callback = [&json_str](const uint8_t *data, size_t size) {
        json_str.append(reinterpret_cast<const char *>(data), size);
    };

    std::vector<std::string> args = {
        "ffprobe", "-v", "error",
        "-protocol_whitelist", "file",
        "-show_entries", "stream=index,codec_type:stream_disposition=default",
        "-of", "json", "-i", to_ffmpeg_file_input(filepath)};

    auto result = ProcessRunner::run(args, callback, 2 * 1024 * 1024);
    if (!result) {
        return tl::unexpected("ffprobe execution failed: " + result.error());
    }
    if (result.value() != 0) {
        return tl::unexpected("ffprobe exited with code: " + std::to_string(result.value()));
    }

    nlohmann::json json_data;
    try {
        json_data = nlohmann::json::parse(json_str);
    } catch (const std::exception &e) {
        return tl::unexpected("Failed to parse ffprobe JSON: " + std::string(e.what()));
    }

    std::optional<int> primary_idx;
    if (json_data.contains("streams") && json_data["streams"].is_array()) {
        for (const auto &stream : json_data["streams"]) {
            auto codec_type = get_json_string(stream, "codec_type");
            if (!codec_type || *codec_type != "audio") {
                continue;
            }
            auto idx = get_json_int(stream, "index");
            if (!idx || *idx < 0) {
                continue;
            }
            if (!primary_idx.has_value()) {
                primary_idx = *idx;
            }
            if (stream.contains("disposition") && stream["disposition"].is_object()) {
                if (auto is_def = get_json_int(stream["disposition"], "default"); is_def && *is_def == 1) {
                    primary_idx = *idx;
                    break;
                }
            }
        }
    }
    return primary_idx;
}

} // namespace

tl::expected<std::string, std::string> AudioHelper::calculate_pcm_hash(
    const std::string &filepath,
    int audio_stream_index) {
    if (contains_nul(filepath)) {
        return tl::unexpected("Invalid file path: contains embedded NUL byte");
    }
    if (audio_stream_index < 0) {
        return tl::unexpected("Invalid audio stream index: must be non-negative");
    }

    Sha256 sha;
    size_t total_bytes = 0;
    auto callback = [&sha, &total_bytes](const uint8_t *data, size_t size) {
        total_bytes += size;
        sha.update(data, size);
    };

    std::vector<std::string> args = {
        "ffmpeg", "-v", "error", "-protocol_whitelist", "file",
        "-i", to_ffmpeg_file_input(filepath),
        "-map", "0:" + std::to_string(audio_stream_index),
        "-f", "s32le", "-acodec", "pcm_s32le", "-"};

    auto result = ProcessRunner::run(args, callback, 0);
    if (!result) {
        return tl::unexpected("Process execution failed: " + result.error());
    }

    if (result.value() != 0) {
        return tl::unexpected("ffmpeg exited with code: " + std::to_string(result.value()));
    }

    if (total_bytes == 0) {
        return tl::unexpected("Decoded PCM stream was empty (0 bytes)");
    }

    return sha.finalize();
}

tl::expected<std::string, std::string> AudioHelper::calculate_pcm_hash(const std::string &filepath) {
    if (contains_nul(filepath)) {
        return tl::unexpected("Invalid file path: contains embedded NUL byte");
    }
    auto stream_idx_res = probe_primary_audio_stream_index(filepath);
    if (!stream_idx_res) {
        return tl::unexpected(stream_idx_res.error());
    }
    if (!stream_idx_res.value().has_value()) {
        return tl::unexpected("No audio stream found in media file");
    }
    return calculate_pcm_hash(filepath, *stream_idx_res.value());
}

namespace {

std::string unescape_ffprobe_flat_value(std::string_view raw) {
    std::string out;
    out.reserve(raw.size());
    for (size_t i = 0; i < raw.size(); ++i) {
        if (raw[i] == '\\' && i + 1 < raw.size()) {
            const char next = raw[i + 1];
            switch (next) {
                case '\\':
                    out.push_back('\\');
                    ++i;
                    continue;
                case '"':
                    out.push_back('"');
                    ++i;
                    continue;
                case '$':
                    out.push_back('$');
                    ++i;
                    continue;
                case '`':
                    out.push_back('`');
                    ++i;
                    continue;
                case 'n':
                    out.push_back('\n');
                    ++i;
                    continue;
                case 'r':
                    out.push_back('\r');
                    ++i;
                    continue;
                case 't':
                    out.push_back('\t');
                    ++i;
                    continue;
                case 'b':
                    out.push_back('\b');
                    ++i;
                    continue;
                case 'f':
                    out.push_back('\f');
                    ++i;
                    continue;
                case '0':
                    out.push_back('\0');
                    ++i;
                    continue;
                case 'x': {
                    if (i + 3 < raw.size()) {
                        auto hex_val = [](char c) -> int {
                            if (c >= '0' && c <= '9') return c - '0';
                            if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
                            if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
                            return -1;
                        };
                        const int hi = hex_val(raw[i + 2]);
                        const int lo = hex_val(raw[i + 3]);
                        if (hi >= 0 && lo >= 0) {
                            out.push_back(static_cast<char>((hi << 4) | lo));
                            i += 3;
                            continue;
                        }
                    }
                    break;
                }
                default:
                    break;
            }
        }
        out.push_back(raw[i]);
    }
    return out;
}

std::string normalize_artist_dedup_key(std::string_view value) {
    return normalize_unicode_name(value);
}

constexpr size_t kMaxRawArtists = 128;
constexpr size_t kMaxExtractedArtistTagBytes = 512;

std::string sanitize_raw_artist_value(std::string_view value) {
    return sanitize_tag_value(value, kMaxExtractedArtistTagBytes);
}

void append_split_artist_values(std::string_view value,
                                std::vector<std::string> &out,
                                std::unordered_set<std::string> &seen) {
    size_t start = 0;
    while (start <= value.size() && out.size() < kMaxRawArtists) {
        size_t end = start;
        while (end < value.size() && value[end] != '\0' && value[end] != ';') {
            ++end;
        }
        std::string piece = trim_unicode_whitespace(value.substr(start, end - start));
        if (piece.size() > kMaxExtractedArtistTagBytes) {
            piece = trim_unicode_whitespace(truncate_utf8_bytes(piece, kMaxExtractedArtistTagBytes));
        }
        if (!piece.empty()) {
            std::string key = normalize_artist_dedup_key(piece);
            if (!key.empty() && seen.insert(std::move(key)).second) {
                out.push_back(std::move(piece));
            }
        }
        if (end >= value.size()) {
            break;
        }
        start = end + 1;
    }
}

} // namespace

FlatTagExtractionResult AudioHelper::parse_ffprobe_flat_tags(std::string_view flat_output) {
    FlatTagExtractionResult result;

    struct TagPool {
        std::optional<std::string> raw_artist;
        std::optional<std::string> album_artist;
        std::optional<std::string> composer;
        std::optional<std::string> title;
        std::optional<std::string> album;
        std::optional<std::string> track;
        std::vector<std::string> plural_artists;
        std::vector<std::string> singular_artists;
    };

    struct FlatTagEntry {
        std::optional<std::string> stream_idx; // nullopt => format.tags.*
        std::string key_lower;
        std::string value;
    };
    std::vector<std::string> stream_order;
    std::unordered_set<std::string> seen_streams;
    std::unordered_map<std::string, std::string> stream_codec_types;
    std::unordered_map<std::string, bool> stream_is_default;
    std::vector<FlatTagEntry> tag_entries;

    constexpr std::string_view kStreamPrefix = "streams.stream.";
    constexpr std::string_view kCodecTypeSuffix = ".codec_type";
    constexpr std::string_view kDispositionDefaultSuffix = ".disposition.default";

    size_t pos = 0;
    while (pos < flat_output.size()) {
        size_t line_end = flat_output.find('\n', pos);
        if (line_end == std::string_view::npos) {
            line_end = flat_output.size();
        }
        std::string_view line = flat_output.substr(pos, line_end - pos);
        if (!line.empty() && line.back() == '\r') {
            line.remove_suffix(1);
        }
        pos = line_end + 1;

        const size_t eq_pos = line.find('=');
        if (eq_pos == std::string_view::npos || eq_pos == 0) {
            continue;
        }
        const std::string_view lhs = line.substr(0, eq_pos);
        std::string_view rhs = line.substr(eq_pos + 1);
        if (!rhs.empty() && rhs.front() == '"') {
            if (rhs.size() < 2 || rhs.back() != '"') {
                continue;
            }
            size_t backslashes = 0;
            for (size_t idx = rhs.size() - 1; idx > 1 && rhs[idx - 1] == '\\'; --idx) {
                ++backslashes;
            }
            if ((backslashes % 2) != 0) {
                continue;
            }
            rhs = rhs.substr(1, rhs.size() - 2);
        }

        if (lhs.rfind("format.tags.", 0) == 0) {
            const std::string_view tag_key = lhs.substr(12);
            tag_entries.push_back(FlatTagEntry{
                std::nullopt,
                to_ascii_lower(std::string(tag_key)),
                unescape_ffprobe_flat_value(rhs),
            });
        } else if (lhs.rfind(kStreamPrefix, 0) == 0) {
            const std::string_view rest = lhs.substr(kStreamPrefix.size());
            const size_t dot_pos = rest.find('.');
            if (dot_pos == std::string_view::npos || dot_pos == 0) {
                continue;
            }
            const std::string stream_idx(rest.substr(0, dot_pos));
            if (seen_streams.insert(stream_idx).second) {
                stream_order.push_back(stream_idx);
            }
            const std::string_view field = rest.substr(dot_pos);
            if (field == kCodecTypeSuffix) {
                stream_codec_types[stream_idx] = to_ascii_lower(unescape_ffprobe_flat_value(rhs));
            } else if (field == kDispositionDefaultSuffix) {
                stream_is_default[stream_idx] =
                    (trim_unicode_whitespace(unescape_ffprobe_flat_value(rhs)) == "1");
            } else if (field.rfind(".tags.", 0) == 0) {
                const std::string_view tag_key = field.substr(6);
                tag_entries.push_back(FlatTagEntry{
                    stream_idx,
                    to_ascii_lower(std::string(tag_key)),
                    unescape_ffprobe_flat_value(rhs),
                });
            }
        }
    }

    // Match JSON-phase primary audio stream selection: prefer first audio stream with
    // disposition.default == 1, falling back to the first audio stream in stream order.
    std::optional<std::string> primary_audio_stream_idx;
    for (const auto &idx : stream_order) {
        auto ct_it = stream_codec_types.find(idx);
        if (ct_it == stream_codec_types.end() || ct_it->second != "audio") {
            continue;
        }
        if (!primary_audio_stream_idx.has_value()) {
            primary_audio_stream_idx = idx;
        }
        auto def_it = stream_is_default.find(idx);
        if (def_it != stream_is_default.end() && def_it->second) {
            primary_audio_stream_idx = idx;
            break;
        }
    }

    TagPool format_pool;
    TagPool audio_stream_pool;

    for (const auto &entry : tag_entries) {
        TagPool *pool = &format_pool;
        if (entry.stream_idx.has_value()) {
            if (!primary_audio_stream_idx.has_value() ||
                *entry.stream_idx != *primary_audio_stream_idx) {
                continue;
            }
            pool = &audio_stream_pool;
        }
        const std::string &key_lower = entry.key_lower;
        const std::string &value = entry.value;

        if (key_lower == "artists") {
            pool->plural_artists.push_back(value);
        } else if (key_lower == "artist") {
            if (!pool->raw_artist.has_value()) {
                std::string sanitized = sanitize_raw_artist_value(value);
                if (!sanitized.empty()) {
                    pool->raw_artist = std::move(sanitized);
                }
            }
            pool->singular_artists.push_back(value);
        } else if (key_lower == "album_artist" || key_lower == "albumartist" || key_lower == "album artist") {
            if (std::string sanitized = sanitize_tag_value(value);
                !pool->album_artist.has_value() && !sanitized.empty()) {
                pool->album_artist = std::move(sanitized);
            }
        } else if (key_lower == "composer") {
            if (std::string sanitized = sanitize_tag_value(value);
                !pool->composer.has_value() && !sanitized.empty()) {
                pool->composer = std::move(sanitized);
            }
        } else if (key_lower == "title") {
            if (std::string sanitized = sanitize_tag_value(value);
                !pool->title.has_value() && !sanitized.empty()) {
                pool->title = std::move(sanitized);
            }
        } else if (key_lower == "album") {
            if (std::string sanitized = sanitize_tag_value(value);
                !pool->album.has_value() && !sanitized.empty()) {
                pool->album = std::move(sanitized);
            }
        } else if (key_lower == "track" || key_lower == "tracknumber") {
            if (std::string sanitized = sanitize_tag_value(value);
                !pool->track.has_value() && !sanitized.empty()) {
                pool->track = std::move(sanitized);
            }
        }
    }

    auto pick_first = [](std::optional<std::string> &primary,
                         std::optional<std::string> &fallback) -> std::optional<std::string> {
        return primary.has_value() ? std::move(primary) : std::move(fallback);
    };
    result.album_artist = pick_first(format_pool.album_artist, audio_stream_pool.album_artist);
    result.composer = pick_first(format_pool.composer, audio_stream_pool.composer);
    result.title = pick_first(format_pool.title, audio_stream_pool.title);
    result.album = pick_first(format_pool.album, audio_stream_pool.album);
    result.track = pick_first(format_pool.track, audio_stream_pool.track);

    auto extract_pool_artists = [](const TagPool &pool, std::vector<std::string> &out) {
        std::unordered_set<std::string> seen;
        const auto &chosen = !pool.plural_artists.empty() ? pool.plural_artists : pool.singular_artists;
        for (const auto &v : chosen) {
            append_split_artist_values(v, out, seen);
        }
        if (out.empty() && !pool.plural_artists.empty() && !pool.singular_artists.empty()) {
            for (const auto &v : pool.singular_artists) {
                append_split_artist_values(v, out, seen);
            }
        }
    };

    // Select raw_artist and raw_artists from the same tag pool so format ARTISTS never mixes
    // with stream ARTIST.
    std::vector<std::string> format_artists;
    extract_pool_artists(format_pool, format_artists);
    const bool use_format_artist_pool = !format_artists.empty() || format_pool.raw_artist.has_value();
    if (use_format_artist_pool) {
        result.raw_artists = std::move(format_artists);
        if (format_pool.raw_artist.has_value()) {
            result.raw_artist = std::move(format_pool.raw_artist);
        } else if (!result.raw_artists.empty()) {
            result.raw_artist = result.raw_artists.front();
        }
    } else {
        extract_pool_artists(audio_stream_pool, result.raw_artists);
        if (audio_stream_pool.raw_artist.has_value()) {
            result.raw_artist = std::move(audio_stream_pool.raw_artist);
        } else if (!result.raw_artists.empty()) {
            result.raw_artist = result.raw_artists.front();
        }
    }

    return result;
}

// extract metadata from media file using ffprobe
tl::expected<MediaMetadata, std::string> AudioHelper::extract_metadata(const std::string &filepath) {
    if (contains_nul(filepath)) {
        return tl::unexpected("Invalid file path: contains embedded NUL byte");
    }
    std::string json_str;
    auto callback = [&json_str](const uint8_t *data, size_t size) {
        json_str.append(reinterpret_cast<const char *>(data), size);
    };

    std::vector<std::string> args = {
        "ffprobe", "-v", "error",
        "-protocol_whitelist", "file",
        "-show_entries",
        "format=format_name,duration,bit_rate:format_tags:"
        "stream=index,sample_rate,channels,bits_per_raw_sample,bits_per_sample,sample_fmt,bit_rate,duration,width,height,codec_name,codec_type:"
        "stream_disposition=default,attached_pic:stream_tags",
        "-of", "json", "-i", to_ffmpeg_file_input(filepath)};

    // Limit output size to 2MB
    auto result = ProcessRunner::run(args, callback, 2 * 1024 * 1024);
    if (!result)
        return tl::unexpected("Process execution failed: " + result.error());

    if (result.value() != 0)
        return tl::unexpected("ffprobe exited with code: " + std::to_string(result.value()));

    nlohmann::json json_data;
    try {
        json_data = nlohmann::json::parse(json_str);
    } catch (const std::exception &e) {
        return tl::unexpected("Failed to parse JSON: " + std::string(e.what()));
    }

    MediaMetadata metadata;
    double audio_duration = 0.0;
    bool has_audio_duration = false;
    std::optional<int64_t> audio_stream_bit_rate;

    if (json_data.contains("format") && json_data["format"].is_object()) {
        if (auto fmt_name = get_json_string(json_data["format"], "format_name");
            fmt_name && !fmt_name->empty()) {
            metadata.format_name = *fmt_name;
        }
    }

    // Select a single primary audio stream (prefer first audio stream with disposition.default == 1,
    // falling back to the first audio stream) so multi-stream files never mix properties or tags across streams.
    const nlohmann::json *primary_audio_stream = nullptr;
    if (json_data.contains("streams") && json_data["streams"].is_array()) {
        for (const auto &stream : json_data["streams"]) {
            auto codec_type = get_json_string(stream, "codec_type");
            if (!codec_type || *codec_type != "audio") {
                continue;
            }
            if (primary_audio_stream == nullptr) {
                primary_audio_stream = &stream;
            }
            if (stream.contains("disposition") && stream["disposition"].is_object()) {
                if (auto is_def = get_json_int(stream["disposition"], "default"); is_def && *is_def == 1) {
                    primary_audio_stream = &stream;
                    break;
                }
            }
        }

        if (primary_audio_stream != nullptr) {
            const auto &stream = *primary_audio_stream;
            if (auto idx = get_json_int(stream, "index"); idx && *idx >= 0) {
                metadata.audio_stream_index = *idx;
            }
            if (auto sr = get_json_int(stream, "sample_rate"); sr && *sr > 0)
                metadata.sample_rate = *sr;
            if (auto ch = get_json_int(stream, "channels"); ch && *ch > 0)
                metadata.channels = *ch;
            if (auto bprs = get_json_int(stream, "bits_per_raw_sample"); bprs && *bprs > 0) {
                metadata.bit_depth = *bprs;
            } else if (auto bps = get_json_int(stream, "bits_per_sample"); bps && *bps > 0) {
                metadata.bit_depth = *bps;
            } else if (auto sfmt = get_json_string(stream, "sample_fmt"); sfmt && !sfmt->empty()) {
                metadata.bit_depth = bit_depth_from_sample_fmt(to_ascii_lower(trim_ascii(*sfmt)));
            }
            if (auto br = get_json_int64(stream, "bit_rate"); br && *br > 0) {
                audio_stream_bit_rate = *br;
            }
            if (auto dur = get_json_double(stream, "duration"); dur && *dur > 0.0) {
                audio_duration = *dur;
                has_audio_duration = true;
            }
            if (auto codec = get_json_string(stream, "codec_name"); codec && !codec->empty()) {
                metadata.audio_codec = *codec;
            }
        }

        const nlohmann::json *primary_video_stream = nullptr;
        bool found_default_video_stream = false;
        for (const auto &stream : json_data["streams"]) {
            auto codec_type = get_json_string(stream, "codec_type");
            if (!codec_type || *codec_type != "video")
                continue;

            bool is_attached_pic = false;
            bool is_default_video = false;
            if (stream.contains("disposition") && stream["disposition"].is_object()) {
                const auto &disp = stream["disposition"];
                if (auto attached = get_json_int(disp, "attached_pic");
                    attached && *attached == 1) {
                    is_attached_pic = true;
                    const bool first_attached_pic = !metadata.has_cover_art;
                    metadata.has_cover_art = true;
                    if (first_attached_pic) {
                        if (auto idx = get_json_int(stream, "index"); idx && *idx >= 0) {
                            metadata.cover_stream_index = *idx;
                        }
                        if (auto w = get_json_int(stream, "width"); w && *w > 0) {
                            metadata.cover_width = *w;
                        }
                        if (auto h = get_json_int(stream, "height"); h && *h > 0) {
                            metadata.cover_height = *h;
                        }
                        if (auto codec = get_json_string(stream, "codec_name"); codec && !codec->empty()) {
                            metadata.cover_codec = *codec;
                        }
                    }
                } else if (auto is_def = get_json_int(disp, "default"); is_def && *is_def == 1) {
                    is_default_video = true;
                }
            }
            if (!is_attached_pic) {
                if (primary_video_stream == nullptr) {
                    primary_video_stream = &stream;
                }
                if (is_default_video && !found_default_video_stream) {
                    primary_video_stream = &stream;
                    found_default_video_stream = true;
                }
            }
        }
        if (primary_video_stream != nullptr) {
            const auto &stream = *primary_video_stream;
            if (auto idx = get_json_int(stream, "index"); idx && *idx >= 0) {
                metadata.video_stream_index = *idx;
            }
            if (auto w = get_json_int(stream, "width"); w && *w > 0) {
                metadata.video_width = *w;
            }
            if (auto h = get_json_int(stream, "height"); h && *h > 0) {
                metadata.video_height = *h;
            }
            if (auto codec = get_json_string(stream, "codec_name"); codec && !codec->empty()) {
                metadata.video_codec = *codec;
            }
        }
    }

    if (has_audio_duration) {
        metadata.duration = audio_duration;
    } else if (json_data.contains("format") && json_data["format"].is_object()) {
        if (auto fmt_dur = get_json_double(json_data["format"], "duration");
            fmt_dur && *fmt_dur > 0.0) {
            metadata.duration = *fmt_dur;
        }
    }

    if (audio_stream_bit_rate.has_value()) {
        metadata.bit_rate = *audio_stream_bit_rate;
    } else if (json_data.contains("format") && json_data["format"].is_object()) {
        if (auto fmt_br = get_json_int64(json_data["format"], "bit_rate"); fmt_br && *fmt_br > 0) {
            metadata.bit_rate = *fmt_br;
        }
    }

    metadata.title = get_tag(json_data, primary_audio_stream, "title");
    if (auto raw_art = get_tag(json_data, primary_audio_stream, "artist"); raw_art.has_value()) {
        std::string sanitized = sanitize_raw_artist_value(*raw_art);
        if (!sanitized.empty()) {
            metadata.artist = std::move(sanitized);
        }
    }
    metadata.album_artist = get_tag(json_data, primary_audio_stream, "album_artist");
    if (!metadata.album_artist.has_value() || trim_unicode_whitespace(*metadata.album_artist).empty()) {
        metadata.album_artist = get_tag(json_data, primary_audio_stream, "albumartist");
    }
    if (!metadata.album_artist.has_value() || trim_unicode_whitespace(*metadata.album_artist).empty()) {
        metadata.album_artist = get_tag(json_data, primary_audio_stream, "album artist");
    }
    metadata.album = get_tag(json_data, primary_audio_stream, "album");
    metadata.date = get_tag(json_data, primary_audio_stream, "date");
    metadata.track = get_tag(json_data, primary_audio_stream, "track");
    if (!metadata.track.has_value() || trim_unicode_whitespace(*metadata.track).empty()) {
        metadata.track = get_tag(json_data, primary_audio_stream, "tracknumber");
    }
    metadata.embedded_lyrics = extract_embedded_lyrics(json_data, primary_audio_stream);
    metadata.composer = get_tag(json_data, primary_audio_stream, "composer");

    // Complement JSON probe with `-of flat` tag extraction only when an audio stream exists
    // so image/video-only probes avoid spawning an unnecessary second ffprobe subprocess.
    // Narrow `-show_entries` to the specific tag keys we parse so huge picture/lyrics tags
    // never exhaust the 2 MiB output cap.
    if (primary_audio_stream != nullptr) {
        std::string flat_str;
        auto flat_cb = [&flat_str](const uint8_t *data, size_t size) {
            flat_str.append(reinterpret_cast<const char *>(data), size);
        };
        std::vector<std::string> flat_args = {
            "ffprobe", "-v", "error",
            "-protocol_whitelist", "file",
            "-show_entries",
            "format_tags=artist,artists,album_artist,albumartist,album artist,composer,title,album,track,tracknumber:"
            "stream=codec_type:"
            "stream_disposition=default:"
            "stream_tags=artist,artists,album_artist,albumartist,album artist,composer,title,album,track,tracknumber",
            "-of", "flat", "-i", to_ffmpeg_file_input(filepath)};
        auto flat_res = ProcessRunner::run(flat_args, flat_cb, 2 * 1024 * 1024);
        if (!flat_res) {
            std::cerr << "[WARN] ffprobe flat tag extraction failed for '" << filepath
                      << "': " << flat_res.error() << "\n";
        } else if (flat_res.value() != 0) {
            std::cerr << "[WARN] ffprobe flat tag extraction exited with code " << flat_res.value()
                      << " for '" << filepath << "'\n";
        } else if (!flat_str.empty()) {
            auto flat_tags = parse_ffprobe_flat_tags(flat_str);
            if (!flat_tags.raw_artists.empty()) {
                metadata.raw_artists = std::move(flat_tags.raw_artists);
            }
            // Prefer first-tag values from `-of flat` over JSON's collapsed last-wins values
            // so `metadata.artist` / `raw_artist` stays consistent with `raw_artists[0]`.
            if (flat_tags.raw_artist.has_value() && !trim_unicode_whitespace(*flat_tags.raw_artist).empty()) {
                metadata.artist = std::move(flat_tags.raw_artist);
            }
            if (flat_tags.album_artist.has_value() && !trim_unicode_whitespace(*flat_tags.album_artist).empty()) {
                metadata.album_artist = std::move(flat_tags.album_artist);
            }
            if (flat_tags.composer.has_value() && !trim_unicode_whitespace(*flat_tags.composer).empty()) {
                metadata.composer = std::move(flat_tags.composer);
            }
            if (flat_tags.title.has_value() && !trim_unicode_whitespace(*flat_tags.title).empty()) {
                metadata.title = std::move(flat_tags.title);
            }
            if (flat_tags.album.has_value() && !trim_unicode_whitespace(*flat_tags.album).empty()) {
                metadata.album = std::move(flat_tags.album);
            }
            if (flat_tags.track.has_value() && !trim_unicode_whitespace(*flat_tags.track).empty()) {
                metadata.track = std::move(flat_tags.track);
            }
        }
    }

    if (metadata.raw_artists.empty() && metadata.artist.has_value() &&
        !trim_unicode_whitespace(*metadata.artist).empty()) {
        std::unordered_set<std::string> seen;
        append_split_artist_values(*metadata.artist, metadata.raw_artists, seen);
    }

    return metadata;
}

tl::expected<std::vector<uint8_t>, std::string> AudioHelper::extract_cover_art(
    const std::string &filepath,
    const MediaMetadata &meta) {
    if (contains_nul(filepath)) {
        return tl::unexpected("Invalid file path: contains embedded NUL byte");
    }
    if (auto precheck = validate_cover_art_precheck(meta); !precheck) {
        return tl::unexpected(precheck.error());
    }

    auto args_res = build_cover_art_ffmpeg_args(filepath, meta);
    if (!args_res) {
        return tl::unexpected(args_res.error());
    }

    std::vector<uint8_t> buffer;
    auto callback = [&buffer](const uint8_t *data, size_t size) {
        buffer.insert(buffer.end(), data, data + size);
    };

    // Limit output to 10MB
    auto result = ProcessRunner::run(args_res.value(), callback, 10 * 1024 * 1024);
    if (!result) {
        return tl::unexpected("Process execution failed: " + result.error());
    }

    if (result.value() != 0) {
        return tl::unexpected("ffmpeg exited with code: " + std::to_string(result.value()));
    }

    if (buffer.empty()) {
        return tl::unexpected("Extracted cover art was empty");
    }

    // Always verify actual bitstream dimensions after extraction (never trust container headers alone).
    if (!validate_image_buffer_dimensions(buffer)) {
        return tl::unexpected(meta.has_cover_art
                                  ? "Embedded cover art has invalid or oversized dimensions"
                                  : "Video stream has invalid or oversized dimensions");
    }

    return buffer;
}

tl::expected<std::vector<uint8_t>, std::string> AudioHelper::extract_cover_art(const std::string &filepath) {
    if (contains_nul(filepath)) {
        return tl::unexpected("Invalid file path: contains embedded NUL byte");
    }
    auto meta_res = extract_metadata(filepath);
    if (!meta_res) {
        return tl::unexpected("Metadata extraction failed: " + meta_res.error());
    }
    return extract_cover_art(filepath, meta_res.value());
}

tl::expected<std::vector<uint8_t>, std::string> AudioHelper::extract_cover_thumbnail(
    const std::string &filepath,
    const MediaMetadata &meta,
    int max_dimension) {
    if (contains_nul(filepath)) {
        return tl::unexpected("Invalid file path: contains embedded NUL byte");
    }
    if (!meta.has_cover_art) {
        return tl::unexpected("No embedded cover art found");
    }

    if (!meta.cover_width.has_value() || !meta.cover_height.has_value() ||
        !ImageService::is_valid_dimensions(*meta.cover_width, *meta.cover_height)) {
        return tl::unexpected("Embedded cover art has invalid or oversized dimensions");
    }

    const int clamped_dim = std::clamp(max_dimension, 32, 512);
    const std::string stream_map =
        (meta.cover_stream_index.has_value() && *meta.cover_stream_index >= 0)
            ? ("0:" + std::to_string(*meta.cover_stream_index))
            : "0:v:0";
    const std::string scale_filter =
        "scale=w='min(" + std::to_string(clamped_dim) + ",iw)':h='min(" + std::to_string(clamped_dim) +
        ",ih)':force_original_aspect_ratio=decrease";

    std::vector<std::string> args = {
        "ffmpeg", "-v", "error",
        "-protocol_whitelist", "file",
        "-i", to_ffmpeg_file_input(filepath),
        "-map", stream_map,
        "-an",
        "-frames:v", "1",
        "-vf", scale_filter,
        "-c:v", "mjpeg",
        "-q:v", "5",
        "-f", "image2pipe", "-"};

    std::vector<uint8_t> buffer;
    auto callback = [&buffer](const uint8_t *data, size_t size) {
        buffer.insert(buffer.end(), data, data + size);
    };

    // Cap thumbnail payload to 256 KiB so FFI JSON responses remain lightweight.
    auto result = ProcessRunner::run(args, callback, 256 * 1024);
    if (!result) {
        return tl::unexpected("Process execution failed: " + result.error());
    }
    if (result.value() != 0) {
        return tl::unexpected("ffmpeg exited with code: " + std::to_string(result.value()));
    }
    if (buffer.empty()) {
        return tl::unexpected("Extracted cover thumbnail was empty");
    }

    return buffer;
}

tl::expected<std::vector<uint8_t>, std::string> AudioHelper::extract_cover_thumbnail(
    const std::string &filepath,
    int max_dimension) {
    if (contains_nul(filepath)) {
        return tl::unexpected("Invalid file path: contains embedded NUL byte");
    }
    auto meta_res = extract_metadata(filepath);
    if (!meta_res) {
        return tl::unexpected("Metadata extraction failed: " + meta_res.error());
    }
    return extract_cover_thumbnail(filepath, meta_res.value(), max_dimension);
}

tl::expected<void, std::string> AudioHelper::extract_cover_art_to_file(const std::string &filepath, const std::string &output_image_path) {
    if (contains_nul(filepath) || contains_nul(output_image_path)) {
        return tl::unexpected("Invalid file path: contains embedded NUL byte");
    }
    auto meta_res = extract_metadata(filepath);
    if (!meta_res) {
        return tl::unexpected("Metadata extraction failed: " + meta_res.error());
    }

    const auto &meta = meta_res.value();
    if (auto precheck = validate_cover_art_precheck(meta); !precheck) {
        return tl::unexpected(precheck.error());
    }

    auto args_res = build_cover_art_ffmpeg_args(filepath, meta);
    if (!args_res) {
        return tl::unexpected(args_res.error());
    }

    std::ofstream out(output_image_path, std::ios::binary | std::ios::trunc);
    if (!out) {
        return tl::unexpected("Failed to open output image file for writing");
    }

    struct OutputFileGuard {
        const std::string &path;
        bool active = true;
        ~OutputFileGuard() noexcept {
            if (!active) return;
            std::error_code ec;
            std::filesystem::remove(path, ec);
        }
    } out_guard{output_image_path};

    bool write_failed = false;
    size_t total_bytes = 0;
    auto callback = [&out, &write_failed, &total_bytes](const uint8_t *data, size_t size) {
        if (write_failed || size == 0) {
            return;
        }
        out.write(reinterpret_cast<const char *>(data), static_cast<std::streamsize>(size));
        if (!out.good()) {
            write_failed = true;
            return;
        }
        total_bytes += size;
    };

    // Limit to 10MB to prevent disk exhaustion DoS
    auto result = ProcessRunner::run(args_res.value(), callback, 10 * 1024 * 1024);
    out.flush();
    const bool flush_failed = !out.good();
    out.close();
    const bool close_failed = out.fail() || out.bad();

    if (!result) {
        return tl::unexpected("Process execution failed or output limit exceeded: " + result.error());
    }

    if (result.value() != 0) {
        return tl::unexpected("ffmpeg exited with code: " + std::to_string(result.value()));
    }

    if (write_failed || flush_failed || close_failed) {
        return tl::unexpected("Failed to write extracted cover art to output file");
    }

    if (total_bytes == 0) {
        return tl::unexpected("Extracted cover art was empty");
    }

    // Always verify actual bitstream dimensions after extraction (never trust container headers alone).
    if (!validate_image_file_dimensions(output_image_path)) {
        return tl::unexpected(meta.has_cover_art
                                  ? "Embedded cover art has invalid or oversized dimensions"
                                  : "Video stream has invalid or oversized dimensions");
    }

    out_guard.active = false;
    return {};
}

namespace {

bool ends_with_case_insensitive(std::string_view str, std::string_view suffix) {
    if (str.length() < suffix.length()) return false;
    auto str_suffix = str.substr(str.length() - suffix.length());
    return std::equal(str_suffix.begin(), str_suffix.end(), suffix.begin(), suffix.end(),
                      [](char a, char b) {
                          return std::tolower(static_cast<unsigned char>(a)) ==
                                 std::tolower(static_cast<unsigned char>(b));
                      });
}

bool contains_case_insensitive(std::string_view str, std::string_view sub) {
    if (sub.empty()) return true;
    if (str.length() < sub.length()) return false;
    auto it = std::search(
        str.begin(), str.end(),
        sub.begin(), sub.end(),
        [](char a, char b) {
            return std::tolower(static_cast<unsigned char>(a)) ==
                   std::tolower(static_cast<unsigned char>(b));
        });
    return it != str.end();
}

std::string extract_base_mime(std::string_view raw_mime) {
    std::string lower = to_ascii_lower(trim_ascii(raw_mime));
    if (const size_t semi = lower.find(';'); semi != std::string::npos) {
        lower = trim_ascii(std::string_view(lower).substr(0, semi));
    }
    return lower;
}

std::optional<std::string> extract_codecs_param(std::string_view raw_mime) {
    const size_t semi = raw_mime.find(';');
    if (semi == std::string_view::npos) {
        return std::nullopt;
    }
    std::string_view rest = raw_mime.substr(semi + 1);
    while (!rest.empty()) {
        const size_t next = rest.find(';');
        std::string_view param = (next == std::string_view::npos) ? rest : rest.substr(0, next);
        const size_t eq = param.find('=');
        if (eq != std::string_view::npos) {
            const std::string key = to_ascii_lower(trim_ascii(param.substr(0, eq)));
            if (key == "codecs") {
                std::string val = to_ascii_lower(trim_ascii(param.substr(eq + 1)));
                if (val.size() >= 2 && ((val.front() == '"' && val.back() == '"') ||
                                        (val.front() == '\'' && val.back() == '\''))) {
                    val = trim_ascii(std::string_view(val).substr(1, val.size() - 2));
                }
                if (!val.empty()) {
                    return val;
                }
            }
        }
        if (next == std::string_view::npos) {
            break;
        }
        rest = rest.substr(next + 1);
    }
    return std::nullopt;
}

std::string normalize_audio_subtype(std::string_view raw_subtype) {
    if (raw_subtype.rfind("x-", 0) == 0) {
        return std::string(raw_subtype.substr(2));
    }
    return std::string(raw_subtype);
}

std::optional<std::string> detect_format_from_extension(std::string_view value) {
    const std::string trimmed = trim_ascii(value);
    if (trimmed.empty()) {
        return std::nullopt;
    }
    if (ends_with_case_insensitive(trimmed, ".flac")) return "FLAC";
    if (ends_with_case_insensitive(trimmed, ".mp3")) return "MP3";
    if (ends_with_case_insensitive(trimmed, ".wav")) return "WAV";
    if (ends_with_case_insensitive(trimmed, ".alac")) return "ALAC";
    if (ends_with_case_insensitive(trimmed, ".aiff") || ends_with_case_insensitive(trimmed, ".aif")) return "AIFF";
    if (ends_with_case_insensitive(trimmed, ".aac") || ends_with_case_insensitive(trimmed, ".m4a")) return "AAC";
    if (ends_with_case_insensitive(trimmed, ".ogg")) return "OGG";
    if (ends_with_case_insensitive(trimmed, ".opus")) return "OPUS";
    if (ends_with_case_insensitive(trimmed, ".webm")) return "WEBM";
    if (ends_with_case_insensitive(trimmed, ".wv")) return "WV";
    if (ends_with_case_insensitive(trimmed, ".ape")) return "APE";
    if (ends_with_case_insensitive(trimmed, ".dsf")) return "DSF";
    if (ends_with_case_insensitive(trimmed, ".dff")) return "DFF";
    return std::nullopt;
}

std::optional<std::string> detect_format_from_audio_subtype(std::string_view subtype) {
    if (subtype == "flac") return "FLAC";
    if (subtype == "mp3" || subtype == "mpeg") return "MP3";
    if (subtype == "wav" || subtype == "wave") return "WAV";
    if (subtype == "alac") return "ALAC";
    if (subtype == "aiff" || subtype == "aif") return "AIFF";
    if (subtype == "aac" || subtype == "mp4" || subtype == "m4a") return "AAC";
    if (subtype == "ogg" || subtype == "vorbis") return "OGG";
    if (subtype == "opus") return "OPUS";
    if (subtype == "webm") return "WEBM";
    if (subtype == "wv" || subtype == "wavpack") return "WV";
    if (subtype == "ape" || subtype == "monkeys-audio") return "APE";
    if (subtype == "dsf") return "DSF";
    if (subtype == "dff") return "DFF";
    if (subtype == "dsd") return "DSD";
    return std::nullopt;
}

bool is_lossless_format_name(std::string_view fmt) {
    return fmt == "FLAC" || fmt == "WAV" || fmt == "ALAC" || fmt == "AIFF" ||
           fmt == "WV" || fmt == "WAVPACK" || fmt == "APE" ||
           fmt == "DSF" || fmt == "DFF" || fmt == "DSD";
}

std::optional<std::string> detect_container_codec_override(
    std::string_view base_mime,
    std::string_view raw_mime) {
    auto codecs_opt = extract_codecs_param(raw_mime);
    if (!codecs_opt.has_value()) {
        return std::nullopt;
    }
    const std::string &codecs = *codecs_opt;
    if (base_mime == "audio/mp4" || base_mime == "audio/m4a" || base_mime == "audio/x-m4a") {
        if (codecs.find("alac") != std::string::npos) return "ALAC";
        if (codecs.find("mp4a") != std::string::npos || codecs.find("aac") != std::string::npos) return "AAC";
    }
    if (base_mime == "audio/webm") {
        if (codecs.find("opus") != std::string::npos) return "OPUS";
        if (codecs.find("vorbis") != std::string::npos) return "OGG";
    }
    return std::nullopt;
}

bool is_asset_lossless(const Asset &asset) {
    const std::string base_mime = extract_base_mime(asset.mime_type);
    if (auto override_fmt = detect_container_codec_override(base_mime, asset.mime_type)) {
        return is_lossless_format_name(*override_fmt);
    }
    if (base_mime.rfind("audio/", 0) == 0) {
        const std::string sub = normalize_audio_subtype(std::string_view(base_mime).substr(6));
        if (!sub.empty() && sub != "octet-stream") {
            if (auto fmt = detect_format_from_audio_subtype(sub)) {
                return is_lossless_format_name(*fmt);
            }
            return false;
        }
        if (auto ext_fmt = detect_format_from_extension(asset.file_hash)) {
            return is_lossless_format_name(*ext_fmt);
        }
        return false;
    }

    if (base_mime == "application/ogg") {
        return false;
    }
    if (base_mime.empty() || base_mime == "application/octet-stream") {
        if (auto ext_fmt = detect_format_from_extension(asset.file_hash)) {
            return is_lossless_format_name(*ext_fmt);
        }
        return false;
    }
    if (base_mime.find('/') != std::string::npos) {
        return false;
    }

    for (std::string_view candidate : {std::string_view(base_mime), std::string_view(asset.file_hash)}) {
        if (auto ext_fmt = detect_format_from_extension(candidate)) {
            return is_lossless_format_name(*ext_fmt);
        }
    }
    return false;
}

std::string detect_asset_codec(const Asset *asset, bool is_lossless) {
    if (asset) {
        const std::string base_mime = extract_base_mime(asset->mime_type);
        if (auto override_fmt = detect_container_codec_override(base_mime, asset->mime_type)) {
            return *override_fmt;
        }
        if (base_mime.rfind("audio/", 0) == 0) {
            const std::string sub = normalize_audio_subtype(std::string_view(base_mime).substr(6));
            if (!sub.empty() && sub != "octet-stream") {
                if (auto fmt = detect_format_from_audio_subtype(sub)) {
                    return *fmt;
                }
                return is_lossless ? "FLAC" : "MP3";
            }
            if (auto ext_fmt = detect_format_from_extension(asset->file_hash)) {
                return *ext_fmt;
            }
            return is_lossless ? "FLAC" : "MP3";
        }

        if (base_mime == "application/ogg") {
            return "OGG";
        }
        if (base_mime.empty() || base_mime == "application/octet-stream") {
            if (auto ext_fmt = detect_format_from_extension(asset->file_hash)) {
                return *ext_fmt;
            }
            return is_lossless ? "FLAC" : "MP3";
        }
        if (base_mime.find('/') != std::string::npos) {
            return is_lossless ? "FLAC" : "MP3";
        }

        for (std::string_view candidate : {std::string_view(base_mime), std::string_view(asset->file_hash)}) {
            if (auto ext_fmt = detect_format_from_extension(candidate)) {
                return *ext_fmt;
            }
        }
    }
    return is_lossless ? "FLAC" : "MP3";
}

AudioQualityInfo evaluate_quality_impl(
    const Audio &audio,
    const Asset &asset,
    const MediaMetadata *meta) {
    const int effective_bit_depth =
        (audio.bit_depth > 0) ? audio.bit_depth : ((meta && meta->bit_depth > 0) ? meta->bit_depth : 0);

    // 1. Bit Depth Score (0~25)
    int bit_depth_score = 0;
    if (effective_bit_depth >= 24) {
        bit_depth_score = 25;
    } else if (effective_bit_depth >= 16) {
        bit_depth_score = 18;
    } else {
        bit_depth_score = 8;
    }

    // 2. Sample Rate Score (0~25)
    const int effective_sample_rate =
        (audio.sample_rate > 0) ? audio.sample_rate : ((meta && meta->sample_rate > 0) ? meta->sample_rate : 0);
    int sample_rate_score = 0;
    if (effective_sample_rate >= 192000) {
        sample_rate_score = 25;
    } else if (effective_sample_rate >= 96000) {
        sample_rate_score = 22;
    } else if (effective_sample_rate >= 88200) {
        sample_rate_score = 20;
    } else if (effective_sample_rate >= 48000) {
        sample_rate_score = 16;
    } else if (effective_sample_rate >= 44100) {
        sample_rate_score = 15;
    } else {
        sample_rate_score = 10;
    }

    int resolution_score = bit_depth_score + sample_rate_score;

    // 3. Codec & Lossless / Bitrate Score (0~45)
    std::optional<std::string> probe_codec;
    if (meta != nullptr) {
        probe_codec = AudioHelper::detect_codec_from_metadata(*meta);
    }

    bool is_lossless = probe_codec.has_value()
                           ? is_lossless_format_name(*probe_codec)
                           : is_asset_lossless(asset);
    int lossless_bitrate_score = 0;
    if (is_lossless) {
        lossless_bitrate_score = 45;
    } else {
        double bitrate = 0.0;
        if (meta != nullptr && meta->bit_rate.has_value() && *meta->bit_rate > 0) {
            bitrate = static_cast<double>(*meta->bit_rate);
        } else if (audio.duration > 0.0 && asset.file_size > 0) {
            bitrate = (static_cast<double>(asset.file_size) * 8.0) / audio.duration;
        }
        if (bitrate >= 320000.0) {
            lossless_bitrate_score = 30;
        } else if (bitrate >= 256000.0) {
            lossless_bitrate_score = 25;
        } else if (bitrate >= 192000.0) {
            lossless_bitrate_score = 18;
        } else if (bitrate >= 128000.0) {
            lossless_bitrate_score = 10;
        } else {
            lossless_bitrate_score = 5;
        }
    }

    // 4. Channels Score (0~5)
    const int effective_channels =
        (audio.channels > 0) ? audio.channels : ((meta && meta->channels > 0) ? meta->channels : 0);
    int channels_score = 0;
    if (effective_channels >= 2) {
        channels_score = 5;
    } else if (effective_channels == 1) {
        channels_score = 2;
    } else {
        channels_score = 0;
    }

    int total_quality_score = resolution_score + lossless_bitrate_score + channels_score;

    // 5. Format string formatting
    std::string codec = probe_codec.has_value()
                            ? *probe_codec
                            : detect_asset_codec(&asset, is_lossless);

    int bit_depth = effective_bit_depth > 0 ? effective_bit_depth : 16;
    std::string bit_depth_str = std::to_string(bit_depth) + "-bit";

    int sample_rate = effective_sample_rate > 0 ? effective_sample_rate : 44100;
    std::string sample_rate_str;
    if (sample_rate % 1000 == 0) {
        sample_rate_str = std::to_string(sample_rate / 1000) + "kHz";
    } else {
        std::ostringstream ss;
        ss << (sample_rate / 1000.0) << "kHz";
        sample_rate_str = ss.str();
    }

    std::string format_str = codec + " " + bit_depth_str + " / " + sample_rate_str;

    AudioQualityInfo result;
    result.quality_score = total_quality_score;
    result.is_lossless = is_lossless;
    result.format = format_str;
    result.file_size = asset.file_size;

    return result;
}

} // namespace

std::optional<std::string> AudioHelper::detect_codec_from_metadata(const MediaMetadata &meta) {
    if (meta.audio_codec.has_value() && !meta.audio_codec->empty()) {
        const std::string codec = to_ascii_lower(trim_ascii(*meta.audio_codec));
        if (codec == "flac") return "FLAC";
        if (codec == "alac") return "ALAC";
        if (codec == "aac") return "AAC";
        if (codec == "mp3") return "MP3";
        if (codec == "opus") return "OPUS";
        if (codec == "vorbis") return "OGG";
        if (codec == "wavpack") return "WV";
        if (codec == "ape") return "APE";
        if (codec.rfind("dsd_", 0) == 0) {
            if (meta.format_name.has_value()) {
                const std::string fmt = to_ascii_lower(trim_ascii(*meta.format_name));
                if (fmt.find("dff") != std::string::npos || fmt.find("dsdiff") != std::string::npos) {
                    return "DFF";
                }
            }
            return "DSF";
        }
        if (codec.rfind("pcm_", 0) == 0) {
            if (meta.format_name.has_value()) {
                const std::string fmt = to_ascii_lower(trim_ascii(*meta.format_name));
                if (fmt.find("aiff") != std::string::npos) {
                    return "AIFF";
                }
            }
            return "WAV";
        }
    }
    return std::nullopt;
}

AudioQualityInfo AudioHelper::evaluate_quality(const Audio &audio, const Asset &asset) {
    return evaluate_quality_impl(audio, asset, nullptr);
}

AudioQualityInfo AudioHelper::evaluate_quality(
    const Audio &audio,
    const Asset &asset,
    const MediaMetadata &meta) {
    return evaluate_quality_impl(audio, asset, &meta);
}

AudioQualityInfo AudioHelper::evaluate_quality(
    const Audio &audio,
    const Asset &asset,
    const std::string &filepath) {
    if (!filepath.empty()) {
        if (auto meta_res = extract_metadata(filepath); meta_res.has_value()) {
            return evaluate_quality_impl(audio, asset, &meta_res.value());
        }
    }
    return evaluate_quality_impl(audio, asset, nullptr);
}

AudioQualityInfo AudioHelper::evaluate_quality(const Audio &audio) {
    if (audio.assets.empty()) {
        Asset default_asset;
        return evaluate_quality(audio, default_asset);
    }

    const Asset *primary_asset = nullptr;
    bool any_lossless = false;

    for (const auto &asset : audio.assets) {
        bool current_lossless = is_asset_lossless(asset);
        if (current_lossless) {
            any_lossless = true;
        }

        if (!primary_asset) {
            primary_asset = &asset;
            continue;
        }

        if (bool primary_is_lossless = is_asset_lossless(*primary_asset);
            current_lossless && !primary_is_lossless) {
            primary_asset = &asset;
        } else if (current_lossless == primary_is_lossless) {
            if (asset.file_size > primary_asset->file_size) {
                primary_asset = &asset;
            }
        }
    }

    auto qinfo = evaluate_quality(audio, *primary_asset);
    if (any_lossless) {
        qinfo.is_lossless = true;
    }
    return qinfo;
}

bool AudioHelper::matches_format(const Asset &asset, const std::string &preferred_format) {
    if (preferred_format.empty()) {
        return false;
    }
    std::string fmt = preferred_format;
    std::transform(fmt.begin(), fmt.end(), fmt.begin(), [](unsigned char c) {
        return std::tolower(c);
    });
    if (!fmt.empty() && fmt.front() == '.') {
        fmt.erase(0, 1);
    }
    if (fmt.rfind("audio/", 0) == 0) {
        fmt.erase(0, 6);
    }
    if (fmt.rfind("x-", 0) == 0) {
        fmt.erase(0, 2);
    }

    const std::string &mime = asset.mime_type;
    const std::string &hash = asset.file_hash;

    if (fmt == "flac") {
        return contains_case_insensitive(mime, "audio/flac") ||
               ends_with_case_insensitive(mime, ".flac") ||
               ends_with_case_insensitive(hash, ".flac");
    }
    if (fmt == "wav") {
        return contains_case_insensitive(mime, "audio/wav") ||
               contains_case_insensitive(mime, "audio/x-wav") ||
               ends_with_case_insensitive(mime, ".wav") ||
               ends_with_case_insensitive(hash, ".wav");
    }
    if (fmt == "mp3" || fmt == "mpeg") {
        return contains_case_insensitive(mime, "audio/mp3") ||
               contains_case_insensitive(mime, "audio/mpeg") ||
               ends_with_case_insensitive(mime, ".mp3") ||
               ends_with_case_insensitive(hash, ".mp3");
    }
    if (fmt == "alac") {
        return contains_case_insensitive(mime, "audio/alac") ||
               (contains_case_insensitive(mime, "codecs=") && contains_case_insensitive(mime, "alac")) ||
               ends_with_case_insensitive(mime, ".alac") ||
               ends_with_case_insensitive(hash, ".alac");
    }
    if (fmt == "aiff" || fmt == "aif") {
        return contains_case_insensitive(mime, "audio/aiff") ||
               contains_case_insensitive(mime, "audio/x-aiff") ||
               ends_with_case_insensitive(mime, ".aiff") ||
               ends_with_case_insensitive(hash, ".aiff") ||
               ends_with_case_insensitive(mime, ".aif") ||
               ends_with_case_insensitive(hash, ".aif");
    }
    if (fmt == "ogg" || fmt == "vorbis") {
        return contains_case_insensitive(mime, "audio/ogg") ||
               contains_case_insensitive(mime, "audio/vorbis") ||
               (contains_case_insensitive(mime, "codecs=") && contains_case_insensitive(mime, "vorbis")) ||
               ends_with_case_insensitive(mime, ".ogg") ||
               ends_with_case_insensitive(hash, ".ogg");
    }
    if (fmt == "opus") {
        return contains_case_insensitive(mime, "audio/opus") ||
               (contains_case_insensitive(mime, "codecs=") && contains_case_insensitive(mime, "opus")) ||
               ends_with_case_insensitive(mime, ".opus") ||
               ends_with_case_insensitive(hash, ".opus");
    }
    if (fmt == "wv" || fmt == "wavpack") {
        return contains_case_insensitive(mime, "audio/wavpack") ||
               contains_case_insensitive(mime, "audio/x-wavpack") ||
               ends_with_case_insensitive(mime, ".wv") ||
               ends_with_case_insensitive(hash, ".wv");
    }
    if (fmt == "ape" || fmt == "monkeys-audio") {
        return contains_case_insensitive(mime, "audio/ape") ||
               contains_case_insensitive(mime, "audio/x-ape") ||
               contains_case_insensitive(mime, "audio/x-monkeys-audio") ||
               ends_with_case_insensitive(mime, ".ape") ||
               ends_with_case_insensitive(hash, ".ape");
    }
    if (fmt == "dsf") {
        return contains_case_insensitive(mime, "audio/dsf") ||
               contains_case_insensitive(mime, "audio/x-dsf") ||
               ends_with_case_insensitive(mime, ".dsf") ||
               ends_with_case_insensitive(hash, ".dsf");
    }
    if (fmt == "dff") {
        return contains_case_insensitive(mime, "audio/dff") ||
               contains_case_insensitive(mime, "audio/x-dff") ||
               ends_with_case_insensitive(mime, ".dff") ||
               ends_with_case_insensitive(hash, ".dff");
    }
    if (fmt == "m4a") {
        return contains_case_insensitive(mime, "audio/m4a") ||
               contains_case_insensitive(mime, "audio/mp4") ||
               ends_with_case_insensitive(mime, ".m4a") ||
               ends_with_case_insensitive(hash, ".m4a");
    }
    if (fmt == "aac") {
        if (contains_case_insensitive(mime, "codecs=") && contains_case_insensitive(mime, "alac")) {
            return false;
        }
        return contains_case_insensitive(mime, "audio/aac") ||
               contains_case_insensitive(mime, "audio/m4a") ||
               contains_case_insensitive(mime, "audio/mp4") ||
               ends_with_case_insensitive(mime, ".aac") ||
               ends_with_case_insensitive(hash, ".aac") ||
               ends_with_case_insensitive(mime, ".m4a") ||
               ends_with_case_insensitive(hash, ".m4a");
    }

    return contains_case_insensitive(mime, fmt) ||
           ends_with_case_insensitive(mime, "." + fmt) ||
           ends_with_case_insensitive(hash, "." + fmt);
}

std::optional<std::string> AudioHelper::format_from_mime_type(
    std::string_view mime_type,
    std::string_view file_hash) {
    const std::string base_mime = extract_base_mime(mime_type);
    if (auto override_fmt = detect_container_codec_override(base_mime, mime_type)) {
        return override_fmt;
    }
    if (base_mime.rfind("audio/", 0) == 0) {
        const std::string sub = normalize_audio_subtype(std::string_view(base_mime).substr(6));
        if (sub.empty() || sub == "octet-stream") {
            return detect_format_from_extension(file_hash);
        }
        if (auto known = detect_format_from_audio_subtype(sub)) {
            return known;
        }
        return to_ascii_upper(sub);
    }

    if (base_mime == "application/ogg") {
        return "OGG";
    }
    if (base_mime.empty() || base_mime == "application/octet-stream") {
        return detect_format_from_extension(file_hash);
    }
    if (base_mime.find('/') != std::string::npos) {
        // Ignore non-audio MIME types such as image/*, text/*, or video/*.
        return std::nullopt;
    }

    if (auto ext_fmt = detect_format_from_extension(base_mime)) {
        return ext_fmt;
    }
    return detect_format_from_extension(file_hash);
}

} // namespace utils
} // namespace lyra
