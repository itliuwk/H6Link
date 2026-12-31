// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

// CarLife SEEK_SUB / SEEK_ADD, from Baidu's vehicle CommonParams.java:
// https://github.com/674809/carlife/blob/master/CarLife-Android-Vehicle/src/com/baidu/carlifevehicle/CommonParams.java
// One-bit HID Consumer usages: Scan Next Track (B5), Scan Previous Track (B6).
enum { H6MediaDescriptorLength = 27 };
static inline unsigned char h6MediaKeyReport(unsigned key) {
    switch (key) {
        case 0x10: return 1;
        case 0x0f: return 2;
        default: return 0;
    }
}
static inline const unsigned char *h6MediaKeyDescriptor(void) {
    static const unsigned char descriptor[H6MediaDescriptorLength] = {
        0x05,0x0c,0x09,0x01,0xa1,0x01,0x15,0x00,0x25,0x01,
        0x09,0xb5,0x09,0xb6,0x75,0x01,0x95,0x02,0x81,0x02,
        0x75,0x06,0x95,0x01,0x81,0x03,0xc0
    };
    return descriptor;
}
