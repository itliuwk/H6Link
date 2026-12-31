// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../ios/SoftwareVideo.h"
int main(int argc,char **argv) {
    assert(argc==3); FILE *input=fopen(argv[1],"rb"),*output=fopen(argv[2],"wb"); assert(input&&output);
    static unsigned char packet[2*1024*1024]; size_t size=fread(packet,1,sizeof(packet),input); assert(size>0 && feof(input));
    int fps[]={10,15,20}, crf[]={18,20,21,22,24,26}, mbps[]={6,8,10,12,14}; unsigned combinations=0;
    for(unsigned i=0;i<3;i++) for(unsigned j=0;j<6;j++) for(unsigned k=0;k<5;k++) {
        H6SoftwareVideo *video=h6SoftVideoCreate(); assert(video);
        assert(!h6SoftVideoConfigure(video,9,18,14)); assert(!h6SoftVideoConfigure(video,21,18,14));
        assert(!h6SoftVideoConfigure(video,20,17,14)); assert(!h6SoftVideoConfigure(video,20,27,14));
        assert(!h6SoftVideoConfigure(video,20,18,5)); assert(!h6SoftVideoConfigure(video,20,18,15));
        assert(h6SoftVideoConfigure(video,fps[i],crf[j],mbps[k]));
        assert(h6SoftVideoDecode(video,packet,size)==1);
        const unsigned char *bytes=NULL; size_t count=0;
        assert(h6SoftVideoEncode(video,&bytes,&count)==1 && count);
        char expected[80]; snprintf(expected,sizeof(expected),"all-IDR %dfps superfast CRF%d VBV%dMbps",fps[i],crf[j],mbps[k]);
        assert(strstr(h6SoftVideoOutputInfo(video),expected));
        assert(!h6SoftVideoConfigure(video,20,18,14));
        assert(fwrite(bytes,1,count,output)==count); combinations++;
        h6SoftVideoDestroy(video);
    }
    fclose(input); fclose(output); assert(combinations==90);
    puts("PASS: 90 video configurations, invalid ranges, locked active encoder, output parameter diagnostics"); return 0;
}

