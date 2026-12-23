/*
 * v0id Play: independent experimental PE32+ loader + bounded x64 interpreter.
 * It does not map guest addresses as host pointers or run untrusted machine code.
 * Supported code is deliberately restricted; unknown features fail closed.
 */
#include "GuestCore.h"
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

#define MAX_SECTIONS 96u
#define MAX_IMAGE (128u * 1024u * 1024u)
#define MAX_STEPS 1000000u
#define MAX_IMPORTS 256u
#define EXEC_FLAG 0x20000000u
typedef struct { uint32_t lo, len, flags; } Section;
typedef struct {
    uint8_t *image;
    uint32_t size, entry;
    Section section[MAX_SECTIONS];
    unsigned count;
    uint32_t exit_iat[MAX_IMPORTS];
    unsigned exit_count;
} Image;
static bool span(size_t n, size_t at, size_t len) { return at <= n && len <= n - at; }
static uint16_t rd16(const uint8_t *p) { return (uint16_t)p[0] | (uint16_t)p[1] << 8; }
static uint32_t rd32(const uint8_t *p) { return (uint32_t)p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24; }
static uint64_t rd64(const uint8_t *p) { return (uint64_t)rd32(p) | (uint64_t)rd32(p+4)<<32; }
static void wr16(uint8_t *p,uint16_t v){ p[0]=(uint8_t)v;p[1]=(uint8_t)(v>>8); }
static void wr32(uint8_t *p,uint32_t v){ for(unsigned i=0;i<4;i++)p[i]=(uint8_t)(v>>(i*8)); }
static bool executable(const Image *im, uint32_t rva, size_t bytes) {
    if(!span(im->size,rva,bytes))return false;
    for(unsigned i=0;i<im->count;i++) {
        Section s=im->section[i];
        if((s.flags&EXEC_FLAG)&&rva>=s.lo&&span(s.len,rva-s.lo,bytes))return true;
    }
    return false;
}
static bool exact_string(const Image *im,uint32_t rva,const char *s,bool fold) {
    size_t n=strlen(s);
    if(!span(im->size,rva,n+1))return false;
    for(size_t i=0;i<n;i++){
        unsigned a=im->image[rva+i],b=(unsigned char)s[i];
        if(fold&&a>='A'&&a<='Z')a+=32;
        if(fold&&b>='A'&&b<='Z')b+=32;
        if(a!=b)return false;
    }
    return im->image[rva+n]==0;
}
static uint32_t imports(Image *im,uint32_t start,uint32_t length) {
    if(start==0&&length==0)return VP_GUEST_OK;
    if(start==0||length<20||!span(im->size,start,length))return VP_GUEST_BAD_PE;
    for(uint32_t off=0;off<=length-20;off+=20) {
        const uint8_t *d=im->image+start+off;
        uint32_t original=rd32(d), name=rd32(d+12), iat=rd32(d+16);
        if(original==0&&name==0&&iat==0&&rd32(d+4)==0&&rd32(d+8)==0)return VP_GUEST_OK;
        if(!exact_string(im,name,"kernel32.dll",true))return VP_GUEST_UNSUPPORTED;
        if(iat==0)return VP_GUEST_BAD_PE;
        uint32_t thunk=original?original:iat;
        bool terminated=false;
        for(unsigned k=0;k<MAX_IMPORTS;k++){
            uint64_t lookup=(uint64_t)thunk+(uint64_t)8*k,slot=(uint64_t)iat+(uint64_t)8*k;
            if(lookup>UINT32_MAX||slot>UINT32_MAX||!span(im->size,(size_t)lookup,8)||!span(im->size,(size_t)slot,8))return VP_GUEST_BAD_PE;
            uint64_t nameptr=rd64(im->image+lookup);
            if(nameptr==0){terminated=true;break;}
            if(nameptr>UINT32_MAX-2||!exact_string(im,(uint32_t)nameptr+2,"ExitProcess",false))return VP_GUEST_UNSUPPORTED;
            if(im->exit_count>=MAX_IMPORTS)return VP_GUEST_UNSUPPORTED;
            im->exit_iat[im->exit_count++]=(uint32_t)slot;
        }
        if(!terminated)return VP_GUEST_BAD_PE;
    }
    return VP_GUEST_BAD_PE;
}
static uint32_t load(const uint8_t *p,size_t n,uint32_t cap,Image *im) {
    if(!p||n<64||p[0]!='M'||p[1]!='Z')return VP_GUEST_BAD_PE;
    uint32_t pe=rd32(p+60);
    if(!span(n,pe,24)||memcmp(p+pe,"PE\0\0",4))return VP_GUEST_BAD_PE;
    if(rd16(p+pe+4)!=0x8664)return VP_GUEST_ARCH;
    uint16_t sections=rd16(p+pe+6),optlen=rd16(p+pe+20),chars=rd16(p+pe+22);
    if(!sections||sections>MAX_SECTIONS||optlen<112||!(chars&2)||!span(n,(size_t)pe+24,optlen))return VP_GUEST_BAD_PE;
    if(chars&0x2000)return VP_GUEST_UNSUPPORTED; // DLL initialization is not implemented
    size_t opt=(size_t)pe+24,table=opt+optlen;
    if(rd16(p+opt)!=0x20b)return VP_GUEST_ARCH;
    if(!span(n,table,(size_t)sections*40))return VP_GUEST_BAD_PE;
    uint32_t entry=rd32(p+opt+16),image_size=rd32(p+opt+56),headers=rd32(p+opt+60);
    if(!image_size||!headers||headers>image_size||headers<table+(size_t)sections*40||!span(n,0,headers)||entry>=image_size)return VP_GUEST_BAD_PE;
    if(cap>MAX_IMAGE)cap=MAX_IMAGE;
    if(image_size>cap)return VP_GUEST_BUDGET;
    uint32_t directories=rd32(p+opt+108);
    if(directories>(optlen-112u)/8u)return VP_GUEST_BAD_PE;
    // TLS, delay-loaded imports and CLR require features this milestone lacks.
    unsigned unsupported[]={9,13,14};
    for(unsigned i=0;i<sizeof(unsupported)/sizeof(*unsupported);i++){
        unsigned d=unsupported[i];
        if(directories>d&&(rd32(p+opt+112+8*d)||rd32(p+opt+116+8*d)))return VP_GUEST_UNSUPPORTED;
    }
    im->image=calloc(1,image_size);
    if(!im->image)return VP_GUEST_BUDGET;
    im->size=image_size;im->entry=entry;
    memcpy(im->image,p,headers);
    for(unsigned i=0;i<sections;i++){
        const uint8_t *s=p+table+i*40;
        uint32_t virtual_size=rd32(s+8),rva=rd32(s+12),raw_size=rd32(s+16),raw=rd32(s+20);
        uint32_t len=virtual_size>raw_size?virtual_size:raw_size;
        if(!len)continue;
        if(rva<headers||!span(image_size,rva,len)||(raw_size&&!span(n,raw,raw_size)))return VP_GUEST_BAD_PE;
        for(unsigned j=0;j<im->count;j++){
            Section prev=im->section[j];
            if((uint64_t)rva+len>prev.lo&&(uint64_t)prev.lo+prev.len>rva)return VP_GUEST_BAD_PE;
        }
        im->section[im->count++]=(Section){rva,len,rd32(s+36)};
        if(raw_size)memcpy(im->image+rva,p+raw,raw_size);
    }
    if(!executable(im,entry,1))return VP_GUEST_BAD_PE;
    if(directories>1)return imports(im,rd32(p+opt+120),rd32(p+opt+124));
    return VP_GUEST_OK;
}
static uint64_t mask(bool wide) { return wide?UINT64_MAX:UINT32_MAX; }
static bool target(uint32_t next,int64_t delta,uint32_t *out){
    int64_t d=(int64_t)next+delta;
    if(d<0||d>UINT32_MAX)return false;
    *out=(uint32_t)d;return true;
}
static VPGuestResult execute(const Image *im,uint64_t cap) {
    VPGuestResult r={.status=VP_GUEST_UNSUPPORTED,.image_bytes=im->size};
    uint64_t reg[16]={0}; reg[4]=0x7fff0000; // abstract stack pointer; no host memory access
    uint32_t calls[128]; unsigned depth=0;
    uint32_t pc=im->entry; bool zero=false;
    if(cap>MAX_STEPS)cap=MAX_STEPS;
    for(uint64_t step=0;step<cap;step++){
        r.instructions=step+1;r.fault_rva=pc;
        if(!executable(im,pc,1)){r.status=VP_GUEST_FAULT;return r;}
        uint8_t rex=0,op=im->image[pc++];
        if((op&0xf0)==0x40){rex=op;if(!executable(im,pc,1)){r.status=VP_GUEST_FAULT;return r;}op=im->image[pc++];}
        bool wide=(rex&8)!=0;uint64_t m=mask(wide);
#define NEED(n) do{if(!executable(im,pc,(n))){r.status=VP_GUEST_FAULT;return r;}}while(0)
#define DONE(v) do{r.status=VP_GUEST_OK;r.exit_code=(uint32_t)(v);return r;}while(0)
        if(op>=0xb8&&op<=0xbf){
            unsigned dst=(op-0xb8)|((rex&1)?8:0);unsigned len=wide?8:4;
            NEED(len);reg[dst]=wide?rd64(im->image+pc):rd32(im->image+pc);pc+=len;continue;
        }
        if(op==0x90&&rex==0)continue;
        if(op==0xc3&&rex==0){
            if(!depth)DONE(reg[0]);
            pc=calls[--depth];continue;
        }
        if(op==0xeb||op==0xe9||op==0xe8||op==0x74||op==0x75) {
            if(rex)return r;
            unsigned len=(op==0xe9||op==0xe8)?4:1;
            NEED(len);int64_t delta=len==4?(int32_t)rd32(im->image+pc):(int8_t)im->image[pc];pc+=len;
            if((op==0x74&&!zero)||(op==0x75&&zero))continue;
            if(op==0xe8){if(depth==128){r.status=VP_GUEST_FAULT;return r;}calls[depth++]=pc;}
            if(!target(pc,delta,&pc)){r.status=VP_GUEST_FAULT;return r;}continue;
        }
        if(op==0x05||op==0x2d||op==0x35||op==0x3d){
            NEED(4);uint32_t raw=rd32(im->image+pc);pc+=4;
            uint64_t imm=wide?(uint64_t)(int64_t)(int32_t)raw:raw;
            uint64_t v=op==5?reg[0]+imm:op==0x35?reg[0]^imm:reg[0]-imm;
            v&=m;zero=v==0;if(op!=0x3d)reg[0]=v;continue;
        }
        if(op==0xff&&rex==0){
            NEED(5);uint8_t mod=im->image[pc++];int32_t delta=(int32_t)rd32(im->image+pc);pc+=4;
            if(mod!=0x15)return r; // CALL [RIP+disp32]: abstract validated ExitProcess slot
            uint32_t slot=0;if(!target(pc,delta,&slot)){r.status=VP_GUEST_FAULT;return r;}
            for(unsigned i=0;i<im->exit_count;i++)if(im->exit_iat[i]==slot)DONE(reg[1]);
            return r;
        }
        if(op==0x31||op==0x33||op==0x89||op==0x8b||op==0x01||op==0x03||op==0x29||op==0x2b||op==0x39||op==0x3b||op==0x85||op==0x81||op==0x83){
            NEED(1);uint8_t mod=im->image[pc++];
            if((mod&0xc0)!=0xc0)return r; // only registers, no arbitrary guest memory
            unsigned a=(mod&7)|((rex&1)?8:0),b=((mod>>3)&7)|((rex&4)?8:0);
            if(op==0x81||op==0x83){
                unsigned group=(mod>>3)&7,len=op==0x81?4:1;
                NEED(len);int64_t signed_imm=len==1?(int8_t)im->image[pc]:(int32_t)rd32(im->image+pc);pc+=len;
                uint64_t imm=(uint64_t)signed_imm,v;
                if(group==0)v=reg[a]+imm;else if(group==5||group==7)v=reg[a]-imm;else if(group==6)v=reg[a]^imm;else return r;
                v&=m;zero=v==0;if(group!=7)reg[a]=v;continue;
            }
            unsigned dst=a,src=b;
            if(op==0x33||op==0x8b||op==0x03||op==0x2b||op==0x3b){dst=b;src=a;}
            if(op==0x89||op==0x8b){reg[dst]=reg[src]&m;continue;}
            uint64_t v=0;
            if(op==0x31||op==0x33)v=reg[dst]^reg[src];
            else if(op==0x01||op==0x03)v=reg[dst]+reg[src];
            else if(op==0x85)v=reg[dst]&reg[src];
            else v=reg[dst]-reg[src];
            v&=m;zero=v==0;if(op!=0x39&&op!=0x3b&&op!=0x85)reg[dst]=v;continue;
        }
        return r;
#undef NEED
#undef DONE
    }
    r.status=VP_GUEST_STEP_LIMIT;r.fault_rva=pc;return r;
}
VPGuestResult vp_guest_run(const uint8_t *file,size_t size,uint32_t max_image,uint64_t steps) {
    Image im={0};VPGuestResult r={0};
    r.status=load(file,size,max_image,&im);r.image_bytes=im.size;
    if(r.status==VP_GUEST_OK)r=execute(&im,steps);
    free(im.image);return r;
}
const char *vp_guest_status_name(uint32_t status){
    switch(status){
    case VP_GUEST_OK:return "Guest exited normally";
    case VP_GUEST_BAD_PE:return "Malformed or unsupported PE layout";
    case VP_GUEST_ARCH:return "Only Windows x64 is supported in this core";
    case VP_GUEST_BUDGET:return "Image exceeds memory budget";
    case VP_GUEST_UNSUPPORTED:return "Unsupported guest instruction or Windows API";
    case VP_GUEST_FAULT:return "Guest address or call-depth fault";
    case VP_GUEST_STEP_LIMIT:return "Instruction budget exhausted";
    default:return "Unknown runtime status";
    }
}
VPGuestResult vp_guest_self_test(void){
    // Original tiny PE32+ fixture: MOV EAX,40; ADD EAX,2; RET.
    uint8_t f[1024]={0};
    f[0]='M';f[1]='Z';wr32(f+60,0x80);
    memcpy(f+0x80,"PE\0\0",4);wr16(f+0x84,0x8664);wr16(f+0x86,1);wr16(f+0x94,0xf0);wr16(f+0x96,2);
    size_t o=0x98;wr16(f+o,0x20b);wr32(f+o+16,0x1000);wr32(f+o+56,0x2000);wr32(f+o+60,0x200);wr32(f+o+108,16);
    size_t s=o+0xf0;memcpy(f+s,".text",5);wr32(f+s+8,0x200);wr32(f+s+12,0x1000);wr32(f+s+16,0x200);wr32(f+s+20,0x200);wr32(f+s+36,0x60000020);
    uint8_t code[]={0xb8,40,0,0,0,0x05,2,0,0,0,0xc3};memcpy(f+0x200,code,sizeof(code));
    return vp_guest_run(f,sizeof(f),0x4000,100);
}
