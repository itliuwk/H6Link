// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include <stdio.h>
#include "../ios/LaunchPolicy.h"
int main(void) {
    unsigned cases=0;
    for(int enabled=0;enabled<2;enabled++) {
        for(int running=0;running<2;running++) {
            for(int background=0;background<2;background++) {
                H6LaunchPolicy policy={0};
                assert(h6ConsumeLaunchAttempt(&policy,enabled,running,background)==
                       (enabled && !running && !background));
                assert(policy.consumed==1);
                // Every later activation stays consumed, including a failure or foreground return.
                for(unsigned i=0;i<1000;i++) assert(!h6ConsumeLaunchAttempt(&policy,1,0,0));
                cases++;
            }
        }
    }
    H6LaunchPolicy manual={0};
    h6CancelLaunchAttempt(&manual);
    assert(!h6ConsumeLaunchAttempt(&manual,1,0,0));
    H6LaunchPolicy stopped={0};
    assert(h6ConsumeLaunchAttempt(&stopped,1,0,0));
    h6CancelLaunchAttempt(&stopped);
    assert(!h6ConsumeLaunchAttempt(&stopped,1,0,0));
    H6LaunchPolicy nextProcess={0};
    assert(h6ConsumeLaunchAttempt(&nextProcess,1,0,0));
    assert(!h6ConsumeLaunchAttempt(NULL,1,0,0));
    h6CancelLaunchAttempt(NULL);
    printf("Launch policy passed, %u state combinations and 8000 repeat activations.\n",cases);
    return 0;
}
