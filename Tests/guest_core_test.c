#include "../Sources/GuestCore.h"
#include "../Sources/GuestJIT.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
static void w16(uint8_t *p,uint16_t v){p[0]=v;p[1]=v>>8;}
static void w32(uint8_t *p,uint32_t v){for(int i=0;i<4;i++)p[i]=v>>(8*i);}
static void fixture(uint8_t *p,const uint8_t *code,size_t len){
 memset(p,0,1024);p[0]='M';p[1]='Z';w32(p+60,0x80);memcpy(p+0x80,"PE\0\0",4);
 w16(p+0x84,0x8664);w16(p+0x86,1);w16(p+0x94,0xf0);w16(p+0x96,2);
 const size_t o=0x98;w16(p+o,0x20b);w32(p+o+16,0x1000);w32(p+o+56,0x2000);w32(p+o+60,0x200);w32(p+o+108,16);
 size_t s=o+0xf0;w32(p+s+8,0x200);w32(p+s+12,0x1000);w32(p+s+16,0x200);w32(p+s+20,0x200);w32(p+s+36,0x60000020);memcpy(p+512,code,len);
}
int main(void){
 VPGuestResult r=vp_guest_self_test();assert(r.status==VP_GUEST_OK&&r.exit_code==42&&r.instructions==3);
 uint8_t p[1024],loop[]={0x31,0xc0,0x83,0xc0,1,0x83,0xf8,42,0x75,0xf8,0xc3};
 fixture(p,loop,sizeof(loop));r=vp_guest_run(p,sizeof(p),0x4000,500);assert(r.status==0&&r.exit_code==42);
 assert(vp_guest_run(p,sizeof(p),0x1000,500).status==VP_GUEST_BUDGET);
 assert(vp_guest_run(p,100,0x4000,500).status==VP_GUEST_BAD_PE);
 const uint8_t infinite[]={0xeb,0xfe};fixture(p,infinite,sizeof(infinite));assert(vp_guest_run(p,sizeof(p),0x4000,5).status==VP_GUEST_STEP_LIMIT);
 const uint8_t invalid[]={0xcc};fixture(p,invalid,sizeof(invalid));assert(vp_guest_run(p,sizeof(p),0x4000,5).status==VP_GUEST_UNSUPPORTED);
 const uint8_t call[]={0xe8,1,0,0,0,0xc3,0xb8,42,0,0,0,0xc3};fixture(p,call,sizeof(call));r=vp_guest_run(p,sizeof(p),0x4000,20);assert(r.status==0&&r.exit_code==42);
 // Import fixture calling an explicitly whitelisted KERNEL32 ExitProcess slot.
 uint8_t exit_code[]={0xb9,42,0,0,0,0xff,0x15,0x95,0,0,0};
 fixture(p,exit_code,sizeof(exit_code));
 w32(p+0x98+120,0x1040);w32(p+0x98+124,40);
 w32(p+512+0x40,0x1080);w32(p+512+0x40+12,0x10c0);w32(p+512+0x40+16,0x10a0);
 w32(p+512+0x80,0x10e0);w32(p+512+0xa0,0x10e0);
 memcpy(p+512+0xc0,"KERNEL32.dll",13);memcpy(p+512+0xe2,"ExitProcess",12);
 r=vp_guest_run(p,sizeof(p),0x4000,20);assert(r.status==0&&r.exit_code==42);
 p[512+0xe2]='X';assert(vp_guest_run(p,sizeof(p),0x4000,20).status==VP_GUEST_UNSUPPORTED);
 uint32_t arm[80];const uint8_t jit[]={0xb8,40,0,0,0,0x05,2,0,0,0,0xc3};
 size_t n=vp_jit_translate(jit,sizeof(jit),arm,80);
 assert(n==6&&arm[0]==(0x52800000u|(40u<<5))&&arm[2]==(0x52800001u|(2u<<5))&&arm[4]==0x0b010000&&arm[5]==0xd65f03c0);
 assert(vp_jit_translate(jit,sizeof(jit),arm,3)==0);
 assert(vp_jit_translate(infinite,sizeof(infinite),arm,80)==0);
 // Actual Win64 stack reads/writes; host-like pointer writes and code writes fail closed.
 uint8_t stackcode[]={0x48,0x83,0xec,0x08,0xc7,0x04,0x24,42,0,0,0,0x8b,0x04,0x24,0x48,0x83,0xc4,0x08,0xc3};
 fixture(p,stackcode,sizeof(stackcode));r=vp_guest_run(p,sizeof(p),0x4000,20);assert(r.status==VP_GUEST_OK&&r.exit_code==42);
 uint8_t badwrite[]={0xc7,0x05,0xf6,0xff,0xff,0xff,42,0,0,0,0xc3};
 fixture(p,badwrite,sizeof(badwrite));assert(vp_guest_run(p,sizeof(p),0x4000,20).status==VP_GUEST_FAULT);
 uint8_t hostaddr[]={0x48,0xb8,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xff,0x89,0x08,0xc3};
 fixture(p,hostaddr,sizeof(hostaddr));assert(vp_guest_run(p,sizeof(p),0x4000,20).status==VP_GUEST_FAULT);
 // The interactive PE renders to the GDI canvas and reads XInput state.
 VPGuestSession *session=vp_session_demo(1024*1024,&r);assert(session&&r.status==VP_GUEST_OK);
 uint32_t frame[VP_SCREEN_WIDTH*VP_SCREEN_HEIGHT];
 VPGuestPad pad={0};vp_session_input(session,pad,0);
 r=vp_session_step(session,1000);assert(r.status==VP_GUEST_YIELDED);
 assert(vp_session_frame(session,frame,VP_SCREEN_WIDTH*VP_SCREEN_HEIGHT)==VP_SCREEN_WIDTH*VP_SCREEN_HEIGHT);
 assert(frame[88*VP_SCREEN_WIDTH+160]==0xffffffff&&frame[116*VP_SCREEN_WIDTH+240]==0xffffffff);
 pad.buttons=8;vp_session_input(session,pad,16);
 r=vp_session_step(session,1000);assert(r.status==VP_GUEST_YIELDED);
 vp_session_frame(session,frame,VP_SCREEN_WIDTH*VP_SCREEN_HEIGHT);
 assert(frame[88*VP_SCREEN_WIDTH+160]==0xff000000&&frame[88*VP_SCREEN_WIDTH+164]==0xffffffff);
 // Sleeping is cooperative and persistent. Multiple frames retain guest registers.
 vp_session_input(session,pad,18);assert(vp_session_step(session,1000).status==VP_GUEST_YIELDED);
 vp_session_input(session,pad,32);assert(vp_session_step(session,1000).status==VP_GUEST_YIELDED);
 vp_session_frame(session,frame,VP_SCREEN_WIDTH*VP_SCREEN_HEIGHT);assert(frame[88*VP_SCREEN_WIDTH+168]==0xffffffff);
 // Reach the original target: only the guest moves it to the opposite corner.
 uint32_t now=32;
 for(unsigned i=0;i<18;i++){now+=16;vp_session_input(session,pad,now);assert(vp_session_step(session,1000).status==VP_GUEST_YIELDED);}
 pad.buttons=2;
 for(unsigned i=0;i<7;i++){now+=16;vp_session_input(session,pad,now);assert(vp_session_step(session,1000).status==VP_GUEST_YIELDED);}
 vp_session_frame(session,frame,VP_SCREEN_WIDTH*VP_SCREEN_HEIGHT);
 assert(frame[40*VP_SCREEN_WIDTH+40]==0xffffffff);
 vp_session_destroy(session);
 assert(!vp_session_demo(4096,&r)&&r.status==VP_GUEST_BUDGET);
 printf("PASS: PE loader, x64 arithmetic/branches/calls, ExitProcess import, unsupported/malformed rejection, memory and instruction limits, ARM64 code emitter, persistent Win64 frame rendering and XInput guest input\n");
 return 0;
}
