// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include "../ios/SoftwareVideo.c"
#include "../ios/PreviewGeometry.h"
#include "../ios/FullscreenGeometry.h"

static uint8_t luma[736*1288], u[368*648], v[368*648], rgba[1280*720*4+32];
static void color(H6SoftwareVideo *video, int y, int cb, int cr, int matrix, int red, int green, int blue) {
    memset(luma,y,sizeof(luma)); memset(u,cb,sizeof(u)); memset(v,cr,sizeof(v)); memset(rgba,0xa5,sizeof(rgba));
    video->colorMatrix=matrix;
    assert(h6SoftVideoCopyPreview(video,rgba,sizeof(rgba))==1);
    for(int i=0;i<1280*720;i++) {
        assert(abs(rgba[4*i]-red)<=2 && abs(rgba[4*i+1]-green)<=2 && abs(rgba[4*i+2]-blue)<=2 && rgba[4*i+3]==255);
    }
    for(size_t i=1280*720*4;i<sizeof(rgba);i++) assert(rgba[i]==0xa5);
}
static void point(double w,double h,double x,double y,int clamp,unsigned ex,unsigned ey) {
    unsigned ox=9999,oy=9999;
    assert(h6PreviewPoint(w,h,x,y,clamp,&ox,&oy)); assert(ox==ex && oy==ey);
}
static void legacy_fill_mapping(void) {
    const double sizes[][2]={{852,393},{932,430},{667,375},{1024,768},{393,852}};
    unsigned seed=79,ox,oy;
    for(unsigned size=0;size<sizeof(sizes)/sizeof(sizes[0]);size++) {
        double w=sizes[size][0],h=sizes[size][1];
        assert(h6PreviewPointWithMode(w,h,0,0,0,1,&ox,&oy) && ox==0 && oy==0);
        assert(h6PreviewPointWithMode(w,h,w,h,0,1,&ox,&oy) && ox==1279 && oy==719);
        assert(h6PreviewPointWithMode(w,h,w/2,h/2,0,1,&ox,&oy) && ox==640 && oy==360);
        assert(h6PreviewPointWithMode(w,h,0,h/2,0,1,&ox,&oy) && ox==0 && oy==360);
        assert(h6PreviewPointWithMode(w,h,w,h/2,0,1,&ox,&oy) && ox==1279 && oy==360);
        assert(h6PreviewPointWithMode(w,h,-10,h+10,1,1,&ox,&oy) && ox==0 && oy==719);
        assert(!h6PreviewPointWithMode(w,h,-1,h/2,0,1,&ox,&oy));
        assert(!h6PreviewPointWithMode(w,h,w/2,h+1,0,1,&ox,&oy));
        for(unsigned i=0;i<10000;i++) {
            seed=seed*1664525u+1013904223u; unsigned x=seed%1280;
            seed=seed*1664525u+1013904223u; unsigned y=seed%720;
            assert(h6PreviewPointWithMode(w,h,(x+.25)*w/1280,(y+.25)*h/720,0,1,&ox,&oy));
            assert(ox==x && oy==y);
        }
    }
    assert(!h6PreviewPointWithMode(0,393,0,0,0,1,&ox,&oy));
    assert(!h6PreviewPointWithMode(852,NAN,0,0,0,1,&ox,&oy));
    puts("PASS: legacy fill mapping corners, clamped drags and 50000 touch round trips");
}
static void fullscreen_safe_content(void) {
    const double cases[][6]={{852,393,0,59,21,59},{852,393,0,59,0,0},
        {852,393,0,0,21,59},{932,430,0,62,21,62},{667,375,0,0,0,0},
        {1024,768,24,0,20,0},{393,852,59,0,34,0},{430,932,62,0,34,0},
        {100,44,0,0,0,0}};
    unsigned seed=83,ox,oy;
    for(unsigned k=0;k<sizeof(cases)/sizeof(cases[0]);k++) {
        const double *c=cases[k]; H6FullscreenLayout l; H6FullscreenContent p;
        assert(h6FullscreenLayout(c[0],c[1],c[2],c[3],c[4],c[5],&l));
        assert(h6FullscreenContent(&l,&p));
        assert(fabs(p.width/1280-p.height/720)<1e-12);
        assert(p.x>=l.left+56-1e-9 && p.y>=l.top-1e-9);
        assert(p.x+p.width<=l.width-l.right+1e-9 && p.y+p.height<=l.height-l.bottom+1e-9);
        assert(p.closeSize==44 && p.closeX>=l.left && p.closeY>=l.top);
        assert(p.closeX+44<=p.x && p.closeY+44<=l.height-l.bottom);
        assert(p.closeX+44<=l.width-l.right);
        // The image is centered in the space after the separate control rail.
        assert(fabs(p.x+p.width/2-(l.left+56+(l.width-l.left-l.right-56)/2))<1e-9);
        // An epsilon inside each corner avoids floating-point letterbox noise.
        point(p.width,p.height,1e-9,1e-9,0,0,0);
        point(p.width,p.height,p.width-1e-9,p.height-1e-9,0,1279,719);
        point(p.width,p.height,-20,p.height+20,1,0,719);
        assert(!h6PreviewPoint(p.width,p.height,p.closeX-p.x,p.closeY-p.y,0,&ox,&oy));
        assert(!h6PreviewPoint(p.width,p.height,-1,p.height/2,0,&ox,&oy));
        assert(!h6PreviewPoint(p.width,p.height,p.width+1,p.height/2,0,&ox,&oy));
        for(unsigned i=0;i<10000;i++) {
            seed=seed*1664525u+1013904223u; unsigned x=seed%1280;
            seed=seed*1664525u+1013904223u; unsigned y=seed%720;
            double canvasX=p.x+(x+.25)*p.width/1280,canvasY=p.y+(y+.25)*p.height/720;
            double screenX=l.rotated?c[0]-canvasY:canvasX,screenY=l.rotated?canvasX:canvasY;
            double localX=(l.rotated?screenY:screenX)-p.x;
            double localY=(l.rotated?c[0]-screenX:screenY)-p.y;
            assert(h6PreviewPoint(p.width,p.height,localX,localY,0,&ox,&oy));
            assert(ox==x && oy==y);
        }
    }
    // Safe-area updates must move the picture even without a size change.
    H6FullscreenLayout l; H6FullscreenContent a,b;
    assert(h6FullscreenLayout(852,393,0,0,0,0,&l) && h6FullscreenContent(&l,&a));
    assert(h6FullscreenLayout(852,393,0,59,21,59,&l) && h6FullscreenContent(&l,&b));
    assert(a.x!=b.x && a.width!=b.width && b.x>a.x);
    assert(!h6FullscreenContent(NULL,&a));
    assert(!h6FullscreenContent(&l,NULL));
    for(int field=0;field<6;field++) {
        for(int invalid=0;invalid<3;invalid++) {
            l=(H6FullscreenLayout){852,393,0,59,21,59,0};
            double value=invalid==0?NAN:invalid==1?INFINITY:-1;
            switch(field) { case 0:l.width=value;break; case 1:l.height=value;break;
                case 2:l.top=value;break; case 3:l.left=value;break;
                case 4:l.bottom=value;break; default:l.right=value; }
            assert(!h6FullscreenContent(&l,&a));
        }
    }
    l=(H6FullscreenLayout){56,393,0,0,0,0,0}; assert(!h6FullscreenContent(&l,&a));
    l=(H6FullscreenLayout){852,43,0,0,0,0,0}; assert(!h6FullscreenContent(&l,&a));
    l=(H6FullscreenLayout){852,393,0,500,0,500,0}; assert(!h6FullscreenContent(&l,&a));
    puts("PASS: aspect-fit safe areas, left/right island, separate 44pt close, insets updates and 90000 offset/rotated touch round trips");
}
static void fullscreen_geometry(void) {
    H6FullscreenLayout layout;
    assert(h6FullscreenLayout(393,852,59,0,34,0,&layout));
    assert(layout.rotated && layout.width==852 && layout.height==393);
    assert(layout.top==0 && layout.left==59 && layout.bottom==0 && layout.right==34);
    // A clockwise canvas maps its local (x,y) to screen (width-y,x).
    // Round trip 10000 points through the rotated view into the existing HID map.
    unsigned seed=71, ox,oy;
    double scale=fmin(layout.width/1280,layout.height/720);
    double left=(layout.width-1280*scale)/2, top=(layout.height-720*scale)/2;
    for(unsigned i=0;i<10000;i++) {
        seed=seed*1664525u+1013904223u; unsigned x=seed%1279;
        seed=seed*1664525u+1013904223u; unsigned y=seed%719;
        double localX=left+(x+.25)*scale,localY=top+(y+.25)*scale;
        double screenX=393-localY,screenY=localX;
        assert(h6PreviewPoint(layout.width,layout.height,screenY,393-screenX,0,&ox,&oy));
        assert(ox==x && oy==y);
    }
    assert(!h6PreviewPoint(layout.width,layout.height,0,layout.height/2,0,&ox,&oy));
    assert(h6FullscreenLayout(852,393,0,59,21,34,&layout));
    assert(!layout.rotated && layout.width==852 && layout.height==393);
    assert(layout.top==0 && layout.left==59 && layout.bottom==21 && layout.right==34);
    assert(h6FullscreenLayout(768,1024,24,0,20,0,&layout) && layout.rotated);
    assert(h6FullscreenLayout(1024,768,24,0,20,0,&layout) && !layout.rotated);
    assert(h6FullscreenLayout(500,500,0,0,0,0,&layout) && !layout.rotated);
    assert(!h6FullscreenLayout(0,852,0,0,0,0,&layout));
    assert(!h6FullscreenLayout(NAN,852,0,0,0,0,&layout));
    assert(!h6FullscreenLayout(393,INFINITY,0,0,0,0,&layout));
    assert(!h6FullscreenLayout(393,852,0,-1,0,0,&layout));
    assert(!h6FullscreenLayout(393,852,0,0,0,INFINITY,&layout));
    assert(!h6FullscreenLayout(393,852,500,0,500,0,&layout));
    assert(!h6FullscreenLayout(393,852,0,200,0,200,&layout));
    assert(!h6FullscreenLayout(393,852,0,0,0,0,NULL));
    puts("PASS: fullscreen landscape layout, rotated safe areas, invalid sizes and 10000 rotated touch coordinates");
}
int main(void) {
    fullscreen_geometry();
    legacy_fill_mapping();
    fullscreen_safe_content();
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
    luma[0]=235; luma[719*1288+1279]=235; luma[1288+1]=235;
    assert(h6SoftVideoCopyPreview(&video,rgba,sizeof(rgba)));
    assert(rgba[0]==255 && rgba[4*(1280*720-1)]==255 && rgba[4]==0);
    // Odd rows/columns must survive, rather than disappearing in half-size sampling.
    assert(rgba[4*(1280+1)]==255 && rgba[4*1280]==0);
    memset(luma,81,sizeof(luma)); memset(u,128,sizeof(u)); memset(v,128,sizeof(v));
    u[648+1]=240;
    assert(h6SoftVideoCopyPreview(&video,rgba,1280*720*4));
    for(unsigned y=0;y<4;y++) for(unsigned x=0;x<4;x++)
        assert(rgba[4*(y*1280+x)+2]==(x>=2 && y>=2 ? 255 : 76));
    memset(rgba,0xa5,sizeof(rgba));
    assert(!h6SoftVideoCopyPreview(&video,rgba,1280*720*4-1));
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

