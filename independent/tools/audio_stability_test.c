// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include <stdio.h>
#include <string.h>
static void write32(unsigned char *p, unsigned v) { p[0]=v>>24; p[1]=v>>16; p[2]=v>>8; p[3]=v; }
enum { VideoData = 0x20001 };
#include "CarLifeOutput/Media.h"
#include "../ios/AudioSignal.h"

static AudioMixer mixer;
static unsigned char scratch[MaxPCMBytes], packet[16 + 1024 * 4];
static void reset(unsigned ms, unsigned rate, unsigned frames) {
    memset(&mixer, 0, sizeof(mixer)); mixer.steady=1; mixer.prebufferFrames=ms*48;
    memset(packet, 0, sizeof(packet)); packet[0]=2; packet[1]=2; write32(packet+4, rate);
    for(unsigned i=0;i<frames*2;i++) { packet[16+2*i]=0xe8; packet[17+2*i]=3; }
}
static void feed(FrameTime now, unsigned frames) {
    assert(mixPCM(&mixer, packet, 16+frames*4, now, scratch));
}
static void continuous(unsigned adaptive) {
    // AAC-LC's real 44.1 kHz / 1024-frame output, delivered with bounded jitter.
    // Simulate thirty minutes on a 1 ms wall clock and an independent 5 ms worker.
    reset(120, 44100, 1024);
    mixer.adaptive=adaptive;
    const unsigned jitter[]={0,240,720,48,1200,480,1440,96};
    FrameTime end=1800ULL*AudioRate, first=4800, last=0;
    unsigned input=0, output=0, peak=0;
    for(FrameTime now=0;now<end;now+=48) {
        while(now>=first+(FrameTime)input*1024*AudioRate/44100+jitter[input%8]) {
            feed(now,1024); input++;
        }
        if(now%240==0 && takePCM(&mixer,now,scratch)) {
            if(last) assert(now-last>=720 && now-last<=1200);
            last=now; output++;
            pcmWritten(&mixer,now);
            for(unsigned i=0;i<AudioChunk;i+=2) assert(sample16(scratch+i)==1000);
            assert(!takePCM(&mixer,now,scratch));
        }
        unsigned buffered=(unsigned)(mixer.end-mixer.head);
        if(buffered>peak) peak=buffered;
        assert(buffered<=120*48+5*ChunkFrames);
    }
    assert(!mixer.underruns && !mixer.trimmedFrames && !mixer.rebases);
    unsigned long long converted=(unsigned long long)input*1024*AudioRate/44100;
    assert(converted >= (unsigned long long)output*ChunkFrames);
    assert(converted-(unsigned long long)output*ChunkFrames < AudioRate/4);
    printf("PASS: 30 minute 44.1kHz/1024-frame jitter replay (adaptive=%u), %u packets, %u chunks, no underrun/trim/rebase, peak %ums\n",adaptive,input,output,peak/48);
}
static void gaps(void) {
    reset(120,AudioRate,ChunkFrames);
    for(unsigned i=0;i<6;i++) feed(100,ChunkFrames);
    // Real samples fill the prebuffer; no second 120 ms timer is added.
    assert(takePCM(&mixer,100,scratch));
    for(unsigned i=1;i<6;i++) assert(takePCM(&mixer,100+i*ChunkFrames,scratch));
    assert(takePCM(&mixer,100+6*ChunkFrames,scratch));
    assert(mixer.underruns==1 && mixer.concealedFrames==ChunkFrames);
    for(unsigned i=0;i<AudioChunk;i++) assert(!scratch[i]);
    // A short gap resumes on the next 20 ms boundary, without re-prebuffering.
    feed(100+6*ChunkFrames+48,ChunkFrames);
    assert(takePCM(&mixer,100+7*ChunkFrames,scratch));
    assert(sample16(scratch+AudioChunk-2)==1000 && mixer.underruns==1);
    unsigned waits=0;
    FrameTime now=100+8*ChunkFrames;
    while(takePCM(&mixer,now,scratch)) { now+=ChunkFrames; waits++; assert(waits<=11); }
    assert(!mixer.deadline && waits==10);
    // A true pause requires actual queued PCM before restarting.
    now+=10*AudioRate;
    for(unsigned i=0;i<5;i++) { feed(now,ChunkFrames); assert(!takePCM(&mixer,now,scratch)); }
    feed(now,ChunkFrames); assert(takePCM(&mixer,now,scratch));
    puts("PASS: short-gap clock continuity, bounded silence, true-pause restart from real PCM");
}
static void stall_and_burst(void) {
    reset(120,AudioRate,ChunkFrames);
    for(unsigned i=0;i<32;i++) feed(100,ChunkFrames);
    assert(mixer.trimmedFrames>0 && mixer.end-mixer.head<=120*48+5*ChunkFrames);
    assert(takePCM(&mixer,100,scratch));
    FrameTime now=100+4*ChunkFrames;
    assert(takePCM(&mixer,now,scratch));
    assert(mixer.rebases==1 && !takePCM(&mixer,now,scratch));
    assert(!takePCM(&mixer,now+ChunkFrames-1,scratch));
    assert(takePCM(&mixer,now+ChunkFrames,scratch));
    // A wakeup ten milliseconds late cannot create a ten millisecond follow-up.
    now+=2*ChunkFrames+480;
    assert(takePCM(&mixer,now,scratch));
    assert(!takePCM(&mixer,now+480,scratch));
    assert(takePCM(&mixer,now+720,scratch));
    // The socket retains that chunk through a partial write for 60 ms.
    now+=720+3*ChunkFrames;
    pcmWritten(&mixer,now);
    assert(!takePCM(&mixer,now,scratch));
    assert(!takePCM(&mixer,now+ChunkFrames-1,scratch));
    assert(takePCM(&mixer,now+ChunkFrames,scratch));
    // Pause resets the clock even if the transport must finish one old packet.
    mixer.deadline=0; pcmWritten(&mixer,now+10*ChunkFrames);
    assert(!mixer.deadline);
    puts("PASS: 32-packet burst without rejection, bounded backlog, stalled reader never bursts catch-up chunks");
}
static void prompts_and_options(void) {
    unsigned options[]={60,80,120,160};
    for(unsigned option=0;option<4;option++) {
        reset(options[option],AudioRate,ChunkFrames);
        for(unsigned i=0;i<options[option]/20;i++) feed(100,ChunkFrames);
        // A simultaneous second stream must mix into the first chunk.
        packet[15]=1; feed(100,ChunkFrames); packet[15]=0;
        assert(takePCM(&mixer,100,scratch));
        assert(sample16(scratch)==2000 && sample16(scratch+AudioChunk-2)==2000);
    }
    // A short partial chunk drains exactly once, then goes to silence.
    reset(60,AudioRate,ChunkFrames);
    for(unsigned i=0;i<3;i++) feed(100,ChunkFrames);
    for(unsigned i=0;i<3;i++) assert(takePCM(&mixer,100+i*ChunkFrames,scratch));
    feed(100+3*ChunkFrames,100);
    assert(takePCM(&mixer,100+3*ChunkFrames,scratch));
    assert(sample16(scratch+396)==0 && sample16(scratch+400)==0);
    // A cue shorter than the selected prebuffer must not remain queued forever.
    reset(160,AudioRate,ChunkFrames); feed(100,ChunkFrames);
    assert(!takePCM(&mixer,100+160*48-1,scratch));
    assert(takePCM(&mixer,100+160*48,scratch));
    assert(sample16(scratch)==1000);
    puts("PASS: four buffer settings, overlapping navigation mix, partial PCM boundary");
}
static void grouped_aac(unsigned adaptive) {
    reset(120,44100,1024); mixer.adaptive=adaptive;
    const FrameTime base=123456ULL*AudioRate+123;
    unsigned groups=0, output=0;
    for(FrameTime now=base;now<base+120ULL*AudioRate;now+=48) {
        if(now>=base+(FrameTime)groups*20*1024*AudioRate/44100) {
            for(unsigned i=0;i<20;i++) feed(now,1024);
            groups++;
        }
        if(takePCM(&mixer,now,scratch)) {
            output++; pcmWritten(&mixer,now+1);
        }
    }
    printf("AAC grouped %s: %u chunks, %u underruns, %u ms silence, %u ms trim, target %u ms\n",
        adaptive ? "adaptive" : "control",output,mixer.underruns,mixer.concealedFrames/48,mixer.trimmedFrames/48,audioTarget(&mixer)/48);
    if(adaptive) { assert(!mixer.trimmedFrames && !mixer.concealedFrames && !mixer.underruns); assert(output>5900); }
    else { assert(mixer.trimmedFrames>30*AudioRate); assert(mixer.underruns>100); }
}
static void irregular_worker(void) {
    reset(120,44100,1024);
    const FrameTime base=123456ULL*AudioRate+123, duration=120ULL*AudioRate;
    FrameTime arrival=base+4800, tick=base+1, previous=0;
    unsigned input=0, output=0, seed=7;
    for(FrameTime now=base;now<base+duration;now+=12) {
        int wake=0;
        if(now>=arrival) {
            feed(now,1024); input++; wake=1;
            seed=seed*1664525u+1013904223u;
            arrival=base+4800+(FrameTime)input*1024*AudioRate/44100+seed%960;
        }
        if(now>=tick) { tick+=240; wake=1; }
        if(wake && takePCM(&mixer,now,scratch)) {
            if(previous) assert(now-previous>=720);
            previous=now; output++;
            pcmWritten(&mixer,now+3);
        }
    }
    printf("irregular: input=%u output=%u underruns=%u trim=%u silence=%u rebase=%u\n",input,output,mixer.underruns,mixer.trimmedFrames/48,mixer.concealedFrames/48,mixer.rebases);
    assert(!mixer.underruns && !mixer.trimmedFrames);
}
static void signal_diagnostics(void) {
    H6AudioSignal signal = {0};
    const float interleaved[] = {0, -.5f, NAN, 1, INFINITY, -1, 1.0f/65536, 1.0f/32768};
    h6SignalFloat(&signal, interleaved, 4, 2);
    assert(signal.samples == 4 && signal.invalid == 2 && signal.nonzero == 0);
    h6SignalFloat(&signal, interleaved + 1, 4, 2);
    assert(signal.samples == 8 && signal.invalid == 2 && signal.nonzero == 4 && signal.peak == 1);
    // Diagnostics must not change even invalid source samples.
    assert(isnan(interleaved[2]) && isinf(interleaved[4]) && interleaved[1] == -.5f);
    const unsigned char extremes[] = {0, 0, 0, 128, 255, 127, 255, 255, 99};
    memset(&signal, 0, sizeof(signal));
    h6SignalS16LE(&signal, extremes, sizeof(extremes));
    assert(signal.samples == 4 && signal.nonzero == 3 && signal.peak == 1 && !signal.invalid);
    // The actual production mixer must preserve nonzero input for wired and
    // local output consumption; zero input remains measurable as silence.
    for (unsigned silent = 0; silent < 2; silent++) {
        reset(120, 44100, 1024);
        if (silent) memset(packet + 16, 0, sizeof(packet) - 16);
        for (unsigned i = 0; i < 6; i++) feed(100, 1024);
        assert(takePCM(&mixer, 100, scratch));
        memset(&signal, 0, sizeof(signal));
        h6SignalS16LE(&signal, scratch, AudioChunk);
        assert(signal.samples == ChunkFrames * 2);
        assert(signal.nonzero == (silent ? 0 : ChunkFrames * 2));
        assert(signal.peak == (silent ? 0 : 1000.0f/32768));
    }
    puts("PASS: signal diagnostics distinguish silence/nonzero PCM, stride, signed extremes, invalid floats and odd byte lengths without changing audio");
}
int main(void) { signal_diagnostics(); grouped_aac(0); grouped_aac(1); irregular_worker(); continuous(0); continuous(1); gaps(); stall_and_burst(); prompts_and_options(); return 0; }
