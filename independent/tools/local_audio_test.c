// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include <stdio.h>
#include <string.h>
static void write32(unsigned char *p, unsigned v) { p[0]=v>>24; p[1]=v>>16; p[2]=v>>8; p[3]=v; }
enum { VideoData = 0x20001 };
#include "../ios/LocalAudioClock.h"
#include "../ios/LocalAudioRoute.h"
static AudioMixer mixer;
static unsigned char scratch[MaxPCMBytes], packet[16+AudioChunk];
static unsigned char submitted[H6LocalAudioBuffers][AudioChunk];
static void route_recovery(void) {
    H6LocalRouteRecovery state={0};
    // Speaker, wired headphones and Bluetooth must never request an override.
    for(unsigned i=0;i<1000;i++) assert(h6LocalRouteStep(&state,0,i*.01)==H6LocalRouteReady);
    assert(state.attempts==0);
    // CarAudio takes over after the engine has started. Notification storms
    // must neither permit feedback rendering nor repeatedly seize the route.
    unsigned attempts=0,limits=0;
    for(unsigned i=0;i<30000;i++) {
        int action=h6LocalRouteStep(&state,1,10+i*.005);
        assert(action!=H6LocalRouteReady);
        attempts+=action==H6LocalRouteTrySpeaker; limits+=action==H6LocalRouteLimit;
        if(i==0 || i==400 || i==800) assert(action==H6LocalRouteTrySpeaker);
    }
    assert(attempts==3 && limits==1 && state.attempts==3);
    // A user-selected external device still works after automatic recovery
    // has been exhausted. A new connection has its own independent budget.
    assert(h6LocalRouteStep(&state,0,200)==H6LocalRouteReady);
    memset(&state,0,sizeof(state));
    assert(h6LocalRouteStep(&state,1,300)==H6LocalRouteTrySpeaker);
    assert(h6LocalRouteStep(&state,0,300.01)==H6LocalRouteReady);
    assert(h6LocalRouteStep(&state,1,300.02)==H6LocalRouteWait);
    puts("PASS: remote route blocks feedback; 30000 notification/pump events cap overrides at 3; external output and reconnect remain available");
}
static void completion_latency(unsigned playbackDelay) {
    memset(&mixer,0,sizeof(mixer)); mixer.steady=mixer.adaptive=1; mixer.prebufferFrames=120*48;
    memset(packet,0,sizeof(packet)); packet[0]=2; packet[1]=2; write32(packet+4,AudioRate);
    unsigned received=0, queued=0, scheduled=0, gaps=0, rendered=0, callbacks=0;
    FrameTime callback[H6LocalAudioBuffers]={0}, nextRender=0;
    for(FrameTime now=48;now<60ULL*AudioRate;now+=48) {
        if(now>=4800+(FrameTime)received*ChunkFrames) {
            assert(mixPCM(&mixer,packet,sizeof(packet),now,scratch)); received++;
        }
        for(unsigned i=0;i<H6LocalAudioBuffers;i++) if(callback[i] && now>=callback[i]) { callback[i]=0; queued--; callbacks++; }
        if(nextRender && now>=nextRender) {
            if(scheduled) {
                scheduled--; rendered++;
                unsigned slot=0; while(slot<H6LocalAudioBuffers && callback[slot]) slot++;
                assert(slot<H6LocalAudioBuffers); callback[slot]=now+playbackDelay+1;
            } else gaps++;
            nextRender+=ChunkFrames;
        }
        if(now%240==0) while(h6TakeLocalPCM(&mixer,now,queued,scratch)) {
            queued++; scheduled++;
            if(!nextRender) nextRender=now+ChunkFrames;
        }
    }
    printf("Local callback latency %ums: %u rendered, %u gaps, %u callbacks\n",playbackDelay/48,rendered,gaps,callbacks);
    if(playbackDelay) assert(gaps>100);
    else assert(!gaps && rendered>2900 && !mixer.trimmedFrames);
}

int main(void) {
    route_recovery();
    completion_latency(120*48); completion_latency(0);
    const unsigned buffers[] = {60,80,120,160};
    for (unsigned option=0; option<4; option++) {
        memset(&mixer,0,sizeof(mixer)); mixer.steady=1; mixer.prebufferFrames=buffers[option]*48;
        memset(packet,0,sizeof(packet)); packet[0]=2; packet[1]=2; write32(packet+4,AudioRate);
        unsigned received=0, played=0, queued=0, read=0, gaps=0;
        FrameTime complete=0, began=0;
        for (FrameTime now=48; now<600ULL*AudioRate; now+=48) {
            FrameTime arrival=4800+(FrameTime)received*ChunkFrames+(received*71u%9)*48;
            if(now>=arrival) {
                for (unsigned i=0;i<ChunkFrames;i++) for(unsigned ch=0;ch<2;ch++) {
                    unsigned value=(received*ChunkFrames+i)%30000;
                    packet[16+4*i+2*ch]=value; packet[17+4*i+2*ch]=value>>8;
                }
                assert(mixPCM(&mixer,packet,sizeof(packet),now,scratch)); received++;
            }
            // Independent hardware playback consumes a chunk every 20 ms, even
            // when a worker wake is late. Validate ordering at actual consumption.
            if(complete && now>=complete) {
                if(queued) {
                    for(unsigned i=0;i<ChunkFrames;i++) for(unsigned ch=0;ch<2;ch++)
                        assert(sample16(submitted[read]+4*i+2*ch)==(int)((played*ChunkFrames+i)%30000));
                    read=(read+1)%H6LocalAudioBuffers; queued--; played++;
                } else gaps++;
                complete+=ChunkFrames;
            }
            // Jittered worker wake, up to four milliseconds later than usual.
            if(now%240==((now/240)%5)*48) {
                while(h6TakeLocalPCM(&mixer,now,queued,scratch)) {
                    assert(queued<H6LocalAudioBuffers);
                    memcpy(submitted[(read+queued)%H6LocalAudioBuffers],scratch,AudioChunk); queued++;
                    if(!began) { began=now; complete=now+ChunkFrames; }
                }
                assert(queued<=H6LocalAudioBuffers);
            }
        }
        assert(began && played>29000 && !gaps && !mixer.underruns && !mixer.trimmedFrames);
        assert(received>=played+queued && received-played<buffers[option]/20+2);
        assert(!h6TakeLocalPCM(&mixer,complete,H6LocalAudioBuffers,scratch));
        // Simulate stopping the hardware graph, discarding queued buffers and
        // clearing the mixer. No previous-mode samples can survive a fresh start.
        memset(&mixer,0,sizeof(mixer)); mixer.steady=1; mixer.prebufferFrames=buffers[option]*48;
        assert(!h6TakeLocalPCM(&mixer,complete+AudioRate,0,scratch));
        printf("PASS: local hardware-clock replay 600 s, prebuffer %u ms, %u ordered chunks, no queue starvation/trim or old samples after reset\n",buffers[option],played);
    }
}
