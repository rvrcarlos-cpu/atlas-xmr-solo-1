// ATLAS V2 laboratory harness, 2026-12-22. SPDX-License-Identifier: GPL-3.0-or-later
// Never run on GitHub or a corporate computer. No pool, network, daemon or donation.
// Expected outputs: tevador/RandomX v1.2.1 commit 102f8acf90a7649ada410de5499a7ec62e49e1da.
#include "crypto/randomx/randomx.h"
#include "crypto/randomx/configuration.h"
#include "crypto/argon2/Impl.h"
#include "base/tools/String.h"
#include <malloc.h>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

struct Vector { const char *key; const char *input; const char *expected; };
static const Vector vectors[] = {
    {"test key 000", "This is a test", "639183aae1bf4c9a35884cb46b09cad9175f04efd7684e7262a0ac1c2f0b4e3f"},
    {"test key 000", "Lorem ipsum dolor sit amet", "300a0adb47603dedb42228ccb2b211104f4da45af709cd7547cd049e9489c969"},
    {"test key 000", "sed do eiusmod tempor incididunt ut labore et dolore magna aliqua", "c36d4ed4191e617309867ed66a443be4075014e2b061bcdaf9ce7b721d2b77a8"},
    {"test key 001", "sed do eiusmod tempor incididunt ut labore et dolore magna aliqua", "e9ff4503201c0c2cca26d285c93ae883f9b1d30c9eb240b820756f2d5a7905fc"}
};

int main(int argc, char **argv) {
    bool jit = false;
    unsigned duration = 0;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--jit") == 0) { jit = true; }
        else if (std::strncmp(argv[i], "--loop-seconds=", 15) == 0) {
            char *end = nullptr;
            const unsigned long parsed = std::strtoul(argv[i] + 15, &end, 10);
            if (!end || *end || parsed < 10 || parsed > 21600) { return 64; }
            duration = static_cast<unsigned>(parsed);
        }
        else { std::fprintf(stderr, "Only --jit and --loop-seconds=10..21600 are accepted\n"); return 64; }
    }
    std::printf("ATLAS V2 LAB ONLY; NOT APPROVED. RandomX Monero V1, software AES, normal pages, light mode, %s\n", jit ? "JIT" : "interpreter");
    std::puts("This light-mode vector workload is not full-mode mining hashrate.");
    randomx_apply_config(RandomX_MoneroConfig);
    randomx_set_huge_pages_jit(false);
    xmrig::argon2::Impl::select(xmrig::String(), false);
    auto *memory = static_cast<uint8_t *>(_aligned_malloc(RANDOMX_CACHE_MAX_SIZE, 4096));
    auto *scratchpad = static_cast<uint8_t *>(_aligned_malloc(RandomX_CurrentConfig.ScratchpadL3_Size, 4096));
    if (!memory || !scratchpad) { _aligned_free(memory); _aligned_free(scratchpad); return 2; }
    const auto flags = jit ? RANDOMX_FLAG_JIT : RANDOMX_FLAG_DEFAULT;
    randomx_cache *cache = randomx_create_cache(flags, memory);
    if (!cache) { _aligned_free(memory); _aligned_free(scratchpad); return 2; }
    randomx_init_cache(cache, vectors[0].key, std::strlen(vectors[0].key));
    randomx_vm *vm = randomx_create_vm(flags, cache, nullptr, scratchpad, 0);
    if (!vm) { randomx_release_cache(cache); _aligned_free(memory); _aligned_free(scratchpad); return 2; }
    const char *currentKey = vectors[0].key;
    const auto start = std::chrono::steady_clock::now();
    uint64_t count = 0;
    bool ok = true;
    do {
        for (unsigned i = 0; i < sizeof(vectors) / sizeof(vectors[0]); ++i) {
            const auto &v = vectors[i];
            if (std::strcmp(currentKey, v.key) != 0) {
                randomx_init_cache(cache, v.key, std::strlen(v.key));
                randomx_vm_set_cache(vm, cache);
                currentKey = v.key;
            }
            uint8_t hash[32];
            randomx_calculate_hash(vm, v.input, std::strlen(v.input), hash);
            char hex[65];
            for (unsigned j = 0; j < 32; ++j) { std::snprintf(hex + j * 2, 3, "%02x", static_cast<unsigned>(hash[j])); }
            hex[64] = 0;
            const bool match = std::strcmp(hex, v.expected) == 0;
            const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
            std::printf("vector=%u count=%llu elapsed=%.3f actual=%s expected=%s result=%s\n", i + 1, static_cast<unsigned long long>(++count), seconds, hex, v.expected, match ? "PASS" : "FAIL");
            std::fflush(stdout);
            if (!match) { ok = false; break; }
        }
        if (!ok) { break; }
    } while (duration && std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count() < duration);
    randomx_destroy_vm(vm);
    randomx_release_cache(cache);
    _aligned_free(scratchpad);
    _aligned_free(memory);
    return ok ? 0 : 1;
}
