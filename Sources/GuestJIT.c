#include "GuestJIT.h"
#include <stdbool.h>
#include <string.h>
#if defined(__APPLE__) && defined(__aarch64__)
#include <TargetConditionals.h>
#include <sys/mman.h>
#include <libkern/OSCacheControl.h>
#include <unistd.h>
#include "Diagnostics.h"
#endif

static uint32_t rd32(const uint8_t *p){return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;}
static bool mov32(uint32_t *a,size_t cap,size_t *n,unsigned dst,uint32_t value){
    if(*n>cap||cap-*n<2)return false;
    a[(*n)++]=0x52800000u|((value&0xffffu)<<5)|dst; // MOVZ Wd, #imm16
    a[(*n)++]=0x72a00000u|((value>>16)<<5)|dst;     // MOVK Wd, #imm16, LSL #16
    return true;
}
// Straight-line accumulator only. No guest pointers, calls or branches can enter the emitted code.
size_t vp_jit_translate(const uint8_t *x86,size_t len,uint32_t *arm,size_t cap){
    if(!x86||!arm||len<6||len>128||cap<3||x86[0]!=0xb8)return 0;
    size_t off=0,n=0;
    while(off<len){
        uint8_t op=x86[off++];
        if(op==0xc3){
            if(off!=len||n>=cap)return 0;
            arm[n++]=0xd65f03c0;return n;
        }
        if(len-off<4)return 0;
        uint32_t value=rd32(x86+off);off+=4;
        if(op==0xb8){if(!mov32(arm,cap,&n,0,value))return 0;}
        else if(op==0x05||op==0x2d||op==0x35){
            if(!mov32(arm,cap,&n,1,value)||n>=cap)return 0;
            arm[n++]=op==0x05?0x0b010000u:op==0x2d?0x4b010000u:0x4a010000u;
        }else return 0;
    }
    return 0;
}
VPJITResult vp_jit_probe(void){
    const uint8_t block[]={0xb8,40,0,0,0,0x05,2,0,0,0,0xc3};
    uint32_t words[80];size_t n=vp_jit_translate(block,sizeof(block),words,80);
    VPJITResult r={.status=1,.instruction_words=(uint32_t)n};
    if(!n)return r;
#if defined(__APPLE__) && defined(__aarch64__) && TARGET_OS_IOS && !TARGET_OS_SIMULATOR
    if(!vp_debugger_attached()){r.status=2;return r;}
    size_t page=(size_t)getpagesize();
    if(page<n*sizeof(*words)){r.status=3;return r;}
    void *mapping=mmap(NULL,page,PROT_READ|PROT_WRITE,MAP_ANON|MAP_PRIVATE,-1,0);
    if(mapping==MAP_FAILED){r.status=3;return r;}
    memcpy(mapping,words,n*sizeof(*words));
    if(mprotect(mapping,page,PROT_READ|PROT_EXEC)!=0){munmap(mapping,page);r.status=4;return r;}
    sys_icache_invalidate(mapping, n*sizeof(*words));
    // The function pointer enters only our validated emitted block.
    uint32_t (*fn)(void)=(uint32_t (*)(void))mapping;
    r.value=fn();munmap(mapping,page);r.status=r.value==42?0:5;
#else
    r.status=6; // emit tested by portable harness; execution needs attached iOS ARM64 debugger
#endif
    return r;
}
