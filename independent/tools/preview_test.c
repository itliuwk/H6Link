// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include "../ios/SoftwareVideo.c"
#include "../ios/PreviewGeometry.h"

static uint8_t luma[736*1288], u[368*648], v[368*648], rgba[640*360*4+32];
static void color(H6SoftwareVideo *video, int y, int cb, int cr, int matrix, int red, int green, int blue) {
    memset(luma,y,sizeof(luma)); memset(u,cb,sizeof(u)); memset(v,cr,sizeof(v)); memset(rgba,0xa5,sizeof(rgba));
    video->colorMatrix=matrix;
    assert(h6SoftVideoCopyPreview(video,rgba,sizeof(rgba))==1);
    for(int i=0;i<640*360;i++) {
        assert(abs(rgba[4*i]-red)<=2 && abs(rgba[4*i+1]-green)<=2 && abs(rgba[4*i+2]-blue)<=2 && rgba[4*i+3]==255);
    }
    for(size_t i=640*360*4;i<sizeof(rgba);i++) assert(rgba[i]==0xa5);
}
static void point(double w,double h,double x,double y,int clamp,unsigned ex,unsigned ey) {
    unsigned ox=9999,oy=9999;
    assert(h6PreviewPoint(w,h,x,y,clamp,&ox,&oy)); assert(ox==ex && oy==ey);
}
int main(void) {
    H6SoftwareVideo video={0};
    assert(!h6SoftVideoCopyPreview(NULL,rgba,sizeof(rgba)));
    assert(!h6SoftVideoCopyPreview(&video,rgba,sizeof(rgba)));
    video.previewReady=video.pictureAllocated=1;
    video.picture.img.plane[0]=luma; video.picture.img.plane[1]=u; video.picture.img.plane[2]=v;
    video.picture.img.i_stride[0]=1288; video.picture.img.i_stride[1]=video.picture.img.i_stride[2]=648;
    for(int matrix=1;matrix<=10;matrix++) {
        color(&video,16,128,128,matrix,0,0,0); color(&video,235,128,128,matrix,255,255,255);
        color(&video,0,0,0,matrix,0, matrix==1?77:matrix>=9?89:135, 0);
    }
    color(&video,81,90,240,6,254,0,0); color(&video,145,54,34,6,0,255,1);
    color(&video,41,240,110,6,0,0,255);
    color(&video,63,102,240,1,255,1,0); color(&video,173,42,26,1,0,255,1);
    color(&video,32,240,118,1,1,0,255);
    color(&video,74,97,240,9,255,0,1);
    color(&video,16,128,128,2,0,0,0);
    luma[0]=235; luma[718*1288+1278]=235;
    assert(h6SoftVideoCopyPreview(&video,rgba,sizeof(rgba)));
    assert(rgba[0]==255 && rgba[4*(640*360-1)]==255 && rgba[4]==0);
    memset(rgba,0xa5,sizeof(rgba));
    assert(!h6SoftVideoCopyPreview(&video,rgba,640*360*4-1));
    assert(!h6SoftVideoCopyPreview(&video,NULL,sizeof(rgba)));
    video.picture.img.i_stride[0]=1279;
    assert(!h6SoftVideoCopyPreview(&video,rgba,sizeof(rgba)));
    for(size_t i=0;i<sizeof(rgba);i++) assert(rgba[i]==0xa5);
    H6SoftwareVideo *live=h6SoftVideoCreate(); assert(live);
    assert(!h6SoftVideoCopyPreview(live,rgba,sizeof(rgba)));
    h6SoftVideoReset(live); assert(!h6SoftVideoCopyPreview(live,rgba,sizeof(rgba))); h6SoftVideoDestroy(live);
    unsigned ox,oy;
    point(320,180,0,0,0,0,0); point(320,180,160,90,0,640,360);
    point(320,180,320,180,0,1279,719); point(320,180,-50,500,1,0,719);
    point(320,320,0,70,0,0,0); point(320,320,320,250,0,1279,719);
    point(400,180,40,0,0,0,0); point(400,180,360,180,0,1279,719);
    assert(!h6PreviewPoint(320,320,150,30,0,&ox,&oy));
    assert(!h6PreviewPoint(400,180,10,50,0,&ox,&oy));
    assert(!h6PreviewPoint(0,180,10,50,0,&ox,&oy));
    assert(!h6PreviewPoint(NAN,180,10,50,0,&ox,&oy));
    assert(!h6PreviewPoint(320,180,INFINITY,50,0,&ox,&oy));
    assert(!h6PreviewPoint(320,180,10,50,0,NULL,&oy));
    // Thousands of arbitrary sizes and drags remain inside the HID domain.
    unsigned seed=13;
    for(int i=0;i<10000;i++) {
        seed=seed*1664525u+1013904223u; double w=1+seed%2000;
        seed=seed*1664525u+1013904223u; double h=1+seed%2000;
        seed=seed*1664525u+1013904223u; double x=(int)(seed%10000)-5000;
        seed=seed*1664525u+1013904223u; double y=(int)(seed%10000)-5000;
        assert(h6PreviewPoint(w,h,x,y,1,&ox,&oy)); assert(ox<1280 && oy<720);
    }
    puts("PASS: preview color matrices, RGBA ownership, padded strides, exact capacity, reset state, letterboxing and 10000 coordinates");
    return 0;
}

