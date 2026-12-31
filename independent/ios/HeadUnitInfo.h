// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <stdint.h>
#include <string.h>
// DeviceInfo schema fields from CarProjection CarlifeDeviceInfoProto.proto.
// Only public product/version metadata is retained. Serial, token and Bluetooth identifiers are skipped.
typedef struct { char value[25][257]; unsigned present; } H6HeadUnit;
static int h6InfoVarint(const unsigned char *p, unsigned size, unsigned *at, uint64_t *v) {
    *v=0;
    for (unsigned shift=0; shift<70 && *at<size; shift+=7) {
        unsigned b=p[(*at)++];
        if (shift==63 && b>1) return 0;
        *v |= (uint64_t)(b&127)<<shift;
        if (!(b&128)) return 1;
    }
    return 0;
}
static int h6PublicField(unsigned f) {
    return f==1 || f==2 || f==3 || f==4 || f==5 || f==6 || f==7 || f==8 || f==10 ||
           f==13 || f==14 || f==15 || f==17 || f==18 || f==19 || f==20 || f==21;
}
static int h6ParseHeadUnit(const unsigned char *p, unsigned size, H6HeadUnit *info) {
    if (!p || !size || size>4096 || !info) return 0;
    H6HeadUnit next={0}; unsigned at=0;
    while (at<size) {
        uint64_t tag, n;
        if (!h6InfoVarint(p,size,&at,&tag) || !(tag>>3) || tag>>3>0x1fffffff) return 0;
        unsigned field=(unsigned)(tag>>3), wire=(unsigned)(tag&7);
        if (wire==2) {
            if (!h6InfoVarint(p,size,&at,&n) || n>size-at) return 0;
            if (field<25 && h6PublicField(field) && field!=21 && n) {
                unsigned count=n>256 ? 256 : (unsigned)n;
                for (unsigned i=0;i<count;i++) next.value[field][i]=p[at+i]<32 || p[at+i]==127 ? ' ' : p[at+i];
                next.value[field][count]=0; next.present|=1U<<field;
            }
            at+=(unsigned)n;
        } else if (wire==0) {
            if (!h6InfoVarint(p,size,&at,&n)) return 0;
            if (field==21) {
                // Decimal conversion without a libc formatting dependency.
                char digits[21]; unsigned count=0;
                do { digits[count++]=(char)('0'+n%10); n/=10; } while(n);
                for (unsigned i=0;i<count;i++) next.value[21][i]=digits[count-i-1];
                next.present|=1U<<21;
            }
        } else if (wire==1 || wire==5) {
            unsigned count=wire==1 ? 8 : 4;
            if (count>size-at) return 0;
            at+=count;
        } else return 0;
    }
    *info=next; return 1;
}
