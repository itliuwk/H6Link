// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../ios/SoftwareVideo.h"

int main(int argc, char **argv) {
    assert(argc == 3 || (argc == 4 && !strcmp(argv[3], "--quality")));
    FILE *input = fopen(argv[1], "rb"), *output = fopen(argv[2], "wb");
    assert(input && output);
    H6SoftwareVideo *video = h6SoftVideoCreate();
    H6SoftwareVideo *display = h6SoftVideoCreate();
    assert(display);
    assert(video);
    const uint8_t *encoded = NULL;
    size_t size = 0;
    assert(h6SoftVideoDecode(video, NULL, 0) < 0);
    assert(h6SoftVideoEncode(video, &encoded, &size) == 0);
    const uint8_t invalid[] = {0,0,0,1,0x65,0xff};
    assert(h6SoftVideoDecode(video, invalid, sizeof(invalid)) < 0);
    assert(strstr(h6SoftVideoError(video, -1), "H.264 packet decode"));
    uint8_t *preview=malloc(1280*720*4); assert(preview);
    uint8_t *local=malloc(1280*720*4); assert(local);
    unsigned total = 0, streams = 0;
    uint32_t header[5];
    while (fread(header, sizeof(header), 1, input) == 1) {
        if (header[4]) { h6SoftVideoReset(video); h6SoftVideoReset(display); assert(!h6SoftVideoCopyPreview(video,preview,1280*720*4)); }
        assert(h6SoftVideoEncode(video, &encoded, &size) == 0);
        for (unsigned i = 0; i < header[0]; i++) {
            uint32_t count;
            assert(fread(&count, sizeof(count), 1, input) == 1 && count && count <= 2 * 1024 * 1024);
            uint8_t *packet = malloc(count);
            assert(packet && fread(packet, 1, count, input) == count);
            int result = h6SoftVideoDecode(video, packet, count);
            if (result != 1) fprintf(stderr, "decode result=%d stream=%u picture=%u full_range=%u\n", result, streams, i, header[3]);
            assert(result == 1);
            assert(h6SoftVideoDecode(display, packet, count)==1);
            assert(h6SoftVideoPrepareDisplay(display)==1);
            assert(h6SoftVideoCopyPreview(display,local,1280*720*4)==1);
            assert(!strcmp(h6SoftVideoOutputInfo(display),"encoder pending"));
            free(packet);
            assert(h6SoftVideoWidth(video) == (int)header[1]);
            assert(h6SoftVideoHeight(video) == (int)header[2]);
            if (!strstr(h6SoftVideoInputInfo(video), header[3] ? "range=full" : "range=limited"))
                fprintf(stderr, "range mismatch stream=%u frame=%u expected=%u actual=%s\n", streams, i, header[3], h6SoftVideoInputInfo(video));
            assert(strstr(h6SoftVideoInputInfo(video), header[3] ? "range=full" : "range=limited"));
            assert(h6SoftVideoEncode(video, &encoded, &size) == 1 && size && size <= 2 * 1024 * 1024);
            uint8_t *snapshot=malloc(size); assert(snapshot); memcpy(snapshot,encoded,size);
            assert(h6SoftVideoCopyPreview(video,preview,1280*720*4)==1);
            assert(!memcmp(local,preview,1280*720*4));
            for(int pixel=0;pixel<1280*720;pixel++) assert(preview[4*pixel+3]==255);
            assert(!memcmp(snapshot,encoded,size)); free(snapshot);
            assert(fwrite(encoded, 1, size, output) == size);
            assert(h6SoftVideoEncode(video, &encoded, &size) == 0);
            total++;
        }
        streams++;
    }
    assert(feof(input) && streams && total);
    if (argc == 3) assert(streams == 4 && total == 240);
    free(preview);
    free(local); h6SoftVideoDestroy(display);
    h6SoftVideoDestroy(video);
    h6SoftVideoDestroy(NULL);
    fclose(input); fclose(output);
    printf("PASS: %u decoded and encoded pictures, dimension change, reset, malformed input and fresh-frame ownership\n", total);
    return 0;
}
