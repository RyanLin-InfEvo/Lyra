/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include <cstring>
#include <fstream>
#include <iomanip>
#include <sstream>

#include "sha256.h"

namespace lyra {
namespace utils {

#define ROTR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
#define CH(x, y, z) (((x) & (y)) ^ (~(x) & (z)))
#define MAJ(x, y, z) (((x) & (y)) ^ ((x) & (z)) ^ ((y) & (z)))
#define EP0(x) (ROTR(x, 2) ^ ROTR(x, 13) ^ ROTR(x, 22))
#define EP1(x) (ROTR(x, 6) ^ ROTR(x, 11) ^ ROTR(x, 25))
#define SIG0(x) (ROTR(x, 7) ^ ROTR(x, 18) ^ ((x) >> 3))
#define SIG1(x) (ROTR(x, 17) ^ ROTR(x, 19) ^ ((x) >> 10))

static const uint32_t K[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};

Sha256::Sha256() {
    m_state[0] = 0x6a09e667;
    m_state[1] = 0xbb67ae85;
    m_state[2] = 0x3c6ef372;
    m_state[3] = 0xa54ff53a;
    m_state[4] = 0x510e527f;
    m_state[5] = 0x9b05688c;
    m_state[6] = 0x1f83d9ab;
    m_state[7] = 0x5be0cd19;

    m_bitlen = 0;
    m_datalen = 0;
}

void Sha256::transform(const uint8_t *message) {
    uint32_t a, b, c, d, e, f, g, h, i, t1, t2, m[64];

    for (i = 0; i < 16; ++i) {
        m[i] = (message[i * 4] << 24) | (message[i * 4 + 1] << 16) | (message[i * 4 + 2] << 8) | (message[i * 4 + 3]);
    }
    for (i = 16; i < 64; ++i) {
        m[i] = SIG1(m[i - 2]) + m[i - 7] + SIG0(m[i - 15]) + m[i - 16];
    }

    a = m_state[0];
    b = m_state[1];
    c = m_state[2];
    d = m_state[3];
    e = m_state[4];
    f = m_state[5];
    g = m_state[6];
    h = m_state[7];

    for (i = 0; i < 64; ++i) {
        t1 = h + EP1(e) + CH(e, f, g) + K[i] + m[i];
        t2 = EP0(a) + MAJ(a, b, c);
        h = g;
        g = f;
        f = e;
        e = d + t1;
        d = c;
        c = b;
        b = a;
        a = t1 + t2;
    }

    m_state[0] += a;
    m_state[1] += b;
    m_state[2] += c;
    m_state[3] += d;
    m_state[4] += e;
    m_state[5] += f;
    m_state[6] += g;
    m_state[7] += h;
}

void Sha256::update(const uint8_t *data, size_t length) {
    for (size_t i = 0; i < length; ++i) {
        m_data[m_datalen] = data[i];
        m_datalen++;
        if (m_datalen == 64) {
            transform(m_data);
            m_bitlen += 512;
            m_datalen = 0;
        }
    }
}

void Sha256::update(const std::string &data) {
    update(reinterpret_cast<const uint8_t *>(data.c_str()), data.length());
}

std::string Sha256::finalize() {
    uint32_t i = m_datalen;

    if (m_datalen < 56) {
        m_data[i++] = 0x80;
        while (i < 56) {
            m_data[i++] = 0x00;
        }
    } else {
        m_data[i++] = 0x80;
        while (i < 64) {
            m_data[i++] = 0x00;
        }
        transform(m_data);
        memset(m_data, 0, 56);
    }

    m_bitlen += m_datalen * 8;
    m_data[63] = m_bitlen;
    m_data[62] = m_bitlen >> 8;
    m_data[61] = m_bitlen >> 16;
    m_data[60] = m_bitlen >> 24;
    m_data[59] = m_bitlen >> 32;
    m_data[58] = m_bitlen >> 40;
    m_data[57] = m_bitlen >> 48;
    m_data[56] = m_bitlen >> 56;
    transform(m_data);

    std::stringstream ss;
    for (i = 0; i < 8; ++i) {
        ss << std::hex << std::setw(8) << std::setfill('0') << m_state[i];
    }

    return ss.str();
}

std::string Sha256::hash_string(const std::string &str) {
    Sha256 ctx;
    ctx.update(str);
    return ctx.finalize();
}

std::string Sha256::hash_bytes(const std::vector<uint8_t> &bytes) {
    Sha256 ctx;
    ctx.update(bytes.data(), bytes.size());
    return ctx.finalize();
}

std::string Sha256::hash_file(const std::string &filepath) {
    std::ifstream file(filepath, std::ios::binary);
    if (!file.is_open()) {
        return "";
    }

    Sha256 ctx;
    char buffer[32768];
    while (file.read(buffer, sizeof(buffer))) {
        ctx.update(reinterpret_cast<const uint8_t *>(buffer), static_cast<size_t>(file.gcount()));
    }
    if (file.bad()) {
        return "";
    }
    if (file.gcount() > 0) {
        ctx.update(reinterpret_cast<const uint8_t *>(buffer), static_cast<size_t>(file.gcount()));
    }

    return ctx.finalize();
}

} // namespace utils
} // namespace lyra
