// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include "../ios/SoftwareVideo.c"
static uint8_t rgba[1280*720*4];
int main(void) {
    H6SoftwareVideo *video=h6SoftVideoCreate(); assert(video);
    assert(h6SoftVideoPrepareDisplay(video)==0 && !video->encoder);
    for(unsigned full=0;full<2;full++) {
        video->latest->format=AV_PIX_FMT_YUV420P;
        video->latest->width=640; video->latest->height=480;
        video->latest->color_range=full ? AVCOL_RANGE_JPEG : AVCOL_RANGE_MPEG;
        video->latest->colorspace=AVCOL_SPC_BT709;
        video->latest->color_primaries=AVCOL_PRI_BT709;
        video->latest->color_trc=AVCOL_TRC_BT709;
        assert(av_frame_get_buffer(video->latest,32)==0);
        for(unsigned p=0;p<3;p++) for(unsigned y=0;y<(p?240:480);y++)
            memset(video->latest->data[p]+y*video->latest->linesize[p],p?128:(full?255:235),p?320:640);
        video->fresh=1;
        for(unsigned repeat=0;repeat<20;repeat++) {
            assert(h6SoftVideoPrepareDisplay(video)==1 && !video->encoder && video->fresh);
            assert(h6SoftVideoCopyPreview(video,rgba,sizeof(rgba))==1);
            // 4:3 content is centered with black bars on the 16:9 canvas.
            for(unsigned y=0;y<720;y++) for(unsigned x=0;x<1280;x++) {
                unsigned at=4*(y*1280+x); int value=x<160 || x>=1120 ? 0:255;
                assert(abs(rgba[at]-value)<=1 && abs(rgba[at+1]-value)<=1 && abs(rgba[at+2]-value)<=1 && rgba[at+3]==255);
            }
        }
        // Preparing a display canvas before encoding must reuse its allocation.
        uint8_t *canvas=video->picture.img.plane[0]; const uint8_t *bytes=NULL; size_t count=0;
        assert(h6SoftVideoEncode(video,&bytes,&count)==1 && count);
        assert(video->picture.img.plane[0]==canvas);
        h6SoftVideoReset(video);
        assert(!h6SoftVideoCopyPreview(video,rgba,sizeof(rgba)));
        assert(h6SoftVideoPrepareDisplay(video)==0);
        h6SoftVideoDestroy(video); video=h6SoftVideoCreate(); assert(video);
    }
    h6SoftVideoDestroy(video);
    puts("PASS: decode-only canvas without encoder, repeated static display, aspect bars, full/limited range, reset and safe later encoding");
}
