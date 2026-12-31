// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include "../ios/SoftwareVideo.c"

int main(void) {
    const uint8_t source[] = {0,64,128,192};
    const uint8_t expected[] = {0,16,48,64,32,48,80,96,96,112,144,160,128,144,176,192};
    uint8_t output[36], mapped[256];
    memset(output, 99, sizeof(output));
    scalePlane(output, 6, 4, 4, source, 2, 2, 2, NULL);
    for (int y = 0; y < 4; y++) {
        assert(!memcmp(output + y * 6, expected + y * 4, 4));
        assert(output[y * 6 + 4] == 99 && output[y * 6 + 5] == 99);
    }
    for (int i = 0; i < 256; i++) mapped[i] = 16 + (i * 219 + 127) / 255;
    scalePlane(output, 6, 4, 4, source, 2, 2, 2, mapped);
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++)
        assert(output[y * 6 + x] == mapped[expected[y * 4 + x]]);
    scalePlane(output, 2, 2, 2, expected, 4, 4, 4, NULL);
    assert(!memcmp(output, (uint8_t[]){24,72,120,168}, 4));
    scalePlane(output, 2, 2, 2, source + 2, -2, 2, 2, NULL);
    assert(!memcmp(output, (uint8_t[]){128,192,0,64}, 4));
    scalePlane(output, 6, 4, 4, source + 2, -2, 2, 2, NULL);
    for (int y = 0; y < 4; y++) assert(!memcmp(output + y * 6, expected + (3 - y) * 4, 4));
    scalePlane(output, 6, 4, 4, source, 1, 1, 1, NULL);
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) assert(!output[y * 6 + x]);
    puts("PASS: bilinear pixel centers, edges, downscale, range conversion, negative stride and destination padding");
    return 0;
}
