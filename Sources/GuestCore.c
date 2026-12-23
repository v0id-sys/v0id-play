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
#define WRITE_FLAG 0x80000000u
#define STACK_SIZE (64u * 1024u)
#define STACK_BASE UINT64_C(0x700000000000)
#define PIXELS (VP_SCREEN_WIDTH * VP_SCREEN_HEIGHT)
#define RET_SENTINEL UINT64_MAX
enum Api { API_EXIT, API_SLEEP, API_TICK, API_DC, API_RELEASE, API_PIXEL, API_PATBLT, API_XINPUT };
typedef struct { uint32_t slot; enum Api api; } Import;
typedef struct { uint32_t lo, len, flags; } Section;
typedef struct {
    uint8_t *image;
    uint32_t size, entry;
    Section section[MAX_SECTIONS];
    unsigned count;
    Import imports[MAX_IMPORTS];
    unsigned import_count;
    uint64_t base;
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
static bool api_name(const Image *im,uint32_t dll,uint32_t name,enum Api *api) {
    struct {const char *dll,*fn;enum Api api;} supported[]={
        {"kernel32.dll","ExitProcess",API_EXIT},{"kernel32.dll","Sleep",API_SLEEP},{"kernel32.dll","GetTickCount",API_TICK},
        {"user32.dll","GetDC",API_DC},{"user32.dll","ReleaseDC",API_RELEASE},
        {"gdi32.dll","SetPixel",API_PIXEL},{"gdi32.dll","PatBlt",API_PATBLT},
        {"xinput1_3.dll","XInputGetState",API_XINPUT},{"xinput1_4.dll","XInputGetState",API_XINPUT},
        {"xinput9_1_0.dll","XInputGetState",API_XINPUT}
    };
    for(unsigned i=0;i<sizeof(supported)/sizeof(*supported);i++)
        if(exact_string(im,dll,supported[i].dll,true)&&exact_string(im,name,supported[i].fn,false)){
            *api=supported[i].api;return true;
        }
    return false;
}
static uint32_t imports(Image *im,uint32_t start,uint32_t length) {
    if(start==0&&length==0)return VP_GUEST_OK;
    if(start==0||length<20||!span(im->size,start,length))return VP_GUEST_BAD_PE;
    for(uint32_t off=0;off<=length-20;off+=20) {
        const uint8_t *d=im->image+start+off;
        uint32_t original=rd32(d), name=rd32(d+12), iat=rd32(d+16);
        if(original==0&&name==0&&iat==0&&rd32(d+4)==0&&rd32(d+8)==0)return VP_GUEST_OK;
        if(iat==0)return VP_GUEST_BAD_PE;
        uint32_t thunk=original?original:iat;
        bool terminated=false;
        for(unsigned k=0;k<MAX_IMPORTS;k++){
            uint64_t lookup=(uint64_t)thunk+(uint64_t)8*k,slot=(uint64_t)iat+(uint64_t)8*k;
            if(lookup>UINT32_MAX||slot>UINT32_MAX||!span(im->size,(size_t)lookup,8)||!span(im->size,(size_t)slot,8))return VP_GUEST_BAD_PE;
            uint64_t nameptr=rd64(im->image+lookup);
            if(nameptr==0){terminated=true;break;}
            enum Api api;
            if(nameptr>UINT32_MAX-2||!api_name(im,name,(uint32_t)nameptr+2,&api))return VP_GUEST_UNSUPPORTED;
            if(im->import_count>=MAX_IMPORTS)return VP_GUEST_UNSUPPORTED;
            im->imports[im->import_count++]=(Import){(uint32_t)slot,api};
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
    im->size=image_size;im->entry=entry;im->base=rd64(p+opt+24);
    if(im->base>UINT64_MAX-image_size || (im->base<STACK_BASE+STACK_SIZE && im->base+image_size>STACK_BASE))return VP_GUEST_BAD_PE;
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
struct VPGuestSession {
    Image im;
    uint64_t reg[16], instructions;
    uint32_t pc, milliseconds, wake, packet, render_work;
    bool zero, finished, sleeping;
    VPGuestResult result;
    uint8_t stack[STACK_SIZE];
    uint32_t frame[PIXELS];
    VPGuestPad pad;
};
static uint8_t *mem(VPGuestSession *s,uint64_t addr,size_t bytes,bool write) {
    if(addr>=STACK_BASE && addr-STACK_BASE<=STACK_SIZE && span(STACK_SIZE,(size_t)(addr-STACK_BASE),bytes))
        return s->stack+(addr-STACK_BASE);
    if(addr<s->im.base || addr-s->im.base>s->im.size)return NULL;
    uint32_t rva=(uint32_t)(addr-s->im.base);
    if(!span(s->im.size,rva,bytes))return NULL;
    for(unsigned i=0;i<s->im.count;i++){
        Section sec=s->im.section[i];
        if(rva>=sec.lo && span(sec.len,rva-sec.lo,bytes) && (!write || (sec.flags&WRITE_FLAG)))
            return s->im.image+rva;
    }
    return NULL;
}
static bool get(VPGuestSession *s,uint64_t addr,unsigned bytes,uint64_t *v){
    uint8_t *p=mem(s,addr,bytes,false);if(!p)return false;
    *v=0;for(unsigned i=0;i<bytes;i++)*v|=(uint64_t)p[i]<<(i*8);return true;
}
static bool put(VPGuestSession *s,uint64_t addr,unsigned bytes,uint64_t v){
    uint8_t *p=mem(s,addr,bytes,true);if(!p)return false;
    for(unsigned i=0;i<bytes;i++)p[i]=(uint8_t)(v>>(i*8));
    return true;
}
static bool push(VPGuestSession *s,uint64_t v){s->reg[4]-=8;return put(s,s->reg[4],8,v);}
static bool pop(VPGuestSession *s,uint64_t *v){if(!get(s,s->reg[4],8,v))return false;s->reg[4]+=8;return true;}
typedef struct {bool direct;unsigned index;uint64_t addr;} Operand;
static bool operand(VPGuestSession *s,uint32_t *pc,uint8_t mod,uint8_t rex,Operand *out){
    unsigned mode=mod>>6, rm=mod&7;out->index=rm|((rex&1)?8:0);out->direct=mode==3;
    if(out->direct)return true;
    uint64_t addr=0;bool rip=false,disp32=mode==2;
    if(rm==4){
        if(!executable(&s->im,*pc,1))return false;
        unsigned sib=s->im.image[(*pc)++],idx=(sib>>3)&7,base=sib&7;
        if(idx!=4||(rex&2))addr+=s->reg[idx|((rex&2)?8:0)]<<(sib>>6);
        if(mode==0&&base==5)disp32=true;
        else addr+=s->reg[base|((rex&1)?8:0)];
    }else if(mode==0&&rm==5){rip=true;disp32=true;}
    else addr=s->reg[out->index];
    if(disp32){if(!executable(&s->im,*pc,4))return false;addr+=(uint64_t)(int64_t)(int32_t)rd32(s->im.image+*pc);*pc+=4;}
    else if(mode==1){if(!executable(&s->im,*pc,1))return false;addr+=(uint64_t)(int64_t)(int8_t)s->im.image[(*pc)++];}
    if(rip)addr+=s->im.base+*pc;
    out->addr=addr;return true;
}
static bool read_op(VPGuestSession *s,Operand a,unsigned n,uint64_t *v){
    if(a.direct){*v=s->reg[a.index]&(n==8?UINT64_MAX:UINT32_MAX);return true;}
    return get(s,a.addr,n,v);
}
static bool write_op(VPGuestSession *s,Operand a,unsigned n,uint64_t v){
    if(a.direct){s->reg[a.index]=v&(n==8?UINT64_MAX:UINT32_MAX);return true;}
    return put(s,a.addr,n,v);
}
static VPGuestResult report(VPGuestSession *s,uint32_t status,uint32_t rva,uint32_t code){
    VPGuestResult r={.status=status,.exit_code=code,.instructions=s->instructions,.fault_rva=rva,.image_bytes=s->im.size};
    if(status!=VP_GUEST_YIELDED&&status!=VP_GUEST_STEP_LIMIT){s->result=r;s->finished=true;}
    return r;
}
static uint32_t api_call(VPGuestSession *s,enum Api api){
    uint64_t *r=s->reg;
    switch(api){
    case API_EXIT:return VP_GUEST_OK;
    case API_SLEEP:s->wake=s->milliseconds+(uint32_t)(r[1]>1000?1000:r[1]);s->sleeping=true;return VP_GUEST_YIELDED;
    case API_TICK:r[0]=s->milliseconds;break;
    case API_DC:r[0]=r[1]==0?1:0;break;
    case API_RELEASE:r[0]=r[1]==0&&r[2]==1?1:0;break;
    case API_PIXEL:{
        uint32_t x=(uint32_t)r[2],y=(uint32_t)r[8],color=(uint32_t)r[9];
        if(r[1]!=1||x>=VP_SCREEN_WIDTH||y>=VP_SCREEN_HEIGHT){r[0]=UINT32_MAX;break;}
        if(s->render_work>=4*PIXELS)return VP_GUEST_BUDGET;
        s->render_work++;s->frame[y*VP_SCREEN_WIDTH+x]=0xff000000u|(color&0xffffffu);r[0]=color&0xffffffu;break;
    }
    case API_PATBLT:{
        uint64_t height=0,rop=0;
        if(!get(s,r[4]+32,4,&height)||!get(s,r[4]+40,4,&rop))return VP_GUEST_FAULT;
        uint32_t x=(uint32_t)r[2],y=(uint32_t)r[8],width=(uint32_t)r[9];
        if(r[1]!=1||x>=VP_SCREEN_WIDTH||y>=VP_SCREEN_HEIGHT||width>VP_SCREEN_WIDTH-x||
           height>VP_SCREEN_HEIGHT-y||(rop!=0x42&&rop!=0xff0062)){r[0]=0;break;}
        uint32_t work=width*(uint32_t)height;
        if(work>4*PIXELS-s->render_work)return VP_GUEST_BUDGET;
        s->render_work+=work;
        uint32_t color=rop==0x42?0xff000000u:0xffffffffu;
        for(uint32_t iy=0;iy<height;iy++)for(uint32_t ix=0;ix<width;ix++)s->frame[(y+iy)*VP_SCREEN_WIDTH+x+ix]=color;
        r[0]=1;break;
    }
    case API_XINPUT:{
        if(r[1]!=0){r[0]=1167;break;}
        uint8_t *p=mem(s,r[2],16,true);if(!p)return VP_GUEST_FAULT;
        wr32(p,s->packet);wr16(p+4,s->pad.buttons);p[6]=s->pad.lt;p[7]=s->pad.rt;
        wr16(p+8,(uint16_t)s->pad.lx);wr16(p+10,(uint16_t)s->pad.ly);
        wr16(p+12,(uint16_t)s->pad.rx);wr16(p+14,(uint16_t)s->pad.ry);r[0]=0;break;
    }}
    return UINT32_MAX; // continue
}
VPGuestResult vp_session_step(VPGuestSession *s,uint64_t cap){
    if(!s)return (VPGuestResult){.status=VP_GUEST_FAULT};
    if(s->finished)return s->result;
    if(s->sleeping){if((int32_t)(s->milliseconds-s->wake)<0)return report(s,VP_GUEST_YIELDED,s->pc,0);s->sleeping=false;}
    s->render_work=0;
    Image *im=&s->im;uint64_t *reg=s->reg;
    uint32_t pc=s->pc;
    if(cap>MAX_STEPS)cap=MAX_STEPS;
    for(uint64_t step=0;step<cap;step++){
        uint32_t start=pc;s->instructions++;
        if(!executable(im,pc,1))return report(s,VP_GUEST_FAULT,start,0);
        uint8_t rex=0,op=im->image[pc++];
#define FAULT() return report(s,VP_GUEST_FAULT,start,0)
#define UNSUP() return report(s,VP_GUEST_UNSUPPORTED,start,0)
#define NEED(n) do{if(!executable(im,pc,(n))){FAULT();}}while(0)
        if((op&0xf0)==0x40){rex=op;NEED(1);op=im->image[pc++];}
        bool wide=(rex&8)!=0;uint64_t m=mask(wide);unsigned bytes=wide?8:4;
        if(op>=0xb8&&op<=0xbf){
            unsigned dst=(op-0xb8)|((rex&1)?8:0),len=bytes;
            NEED(len);reg[dst]=wide?rd64(im->image+pc):rd32(im->image+pc);pc+=len;continue;
        }
        if(op>=0x50&&op<=0x57){if(!push(s,reg[(op-0x50)|((rex&1)?8:0)])){FAULT();}continue;}
        if(op>=0x58&&op<=0x5f){uint64_t v;if(!pop(s,&v)){FAULT();}reg[(op-0x58)|((rex&1)?8:0)]=v;continue;}
        if(op==0x90&&rex==0)continue;
        if(op==0xc3&&rex==0){
            uint64_t addr;if(!pop(s,&addr)){FAULT();}
            if(addr==RET_SENTINEL)return report(s,VP_GUEST_OK,start,(uint32_t)reg[0]);
            if(addr<im->base||addr-im->base>UINT32_MAX){FAULT();}pc=(uint32_t)(addr-im->base);continue;
        }
        if(op==0xeb||op==0xe9||op==0xe8||op==0x74||op==0x75){
            if(rex){UNSUP();}unsigned len=(op==0xe9||op==0xe8)?4:1;
            NEED(len);int64_t delta=len==4?(int32_t)rd32(im->image+pc):(int8_t)im->image[pc];pc+=len;
            if((op==0x74&&!s->zero)||(op==0x75&&s->zero))continue;
            if(op==0xe8&&!push(s,im->base+pc)){FAULT();}
            if(!target(pc,delta,&pc)){FAULT();}continue;
        }
        if(op==0x05||op==0x2d||op==0x35||op==0x3d){
            NEED(4);uint32_t raw=rd32(im->image+pc);pc+=4;
            uint64_t imm=wide?(uint64_t)(int64_t)(int32_t)raw:raw;
            uint64_t v=op==5?reg[0]+imm:op==0x35?reg[0]^imm:reg[0]-imm;
            v&=m;s->zero=v==0;if(op!=0x3d)reg[0]=v;continue;
        }
        if(op==0xff&&rex==0){
            NEED(5);uint8_t mod=im->image[pc++];int32_t delta=(int32_t)rd32(im->image+pc);pc+=4;
            if(mod!=0x15){UNSUP();}uint32_t slot=0;if(!target(pc,delta,&slot)){FAULT();}
            bool found=false;
            for(unsigned i=0;i<im->import_count;i++)if(im->imports[i].slot==slot){
                found=true;uint32_t result=api_call(s,im->imports[i].api);
                if(result==VP_GUEST_OK)return report(s,result,start,(uint32_t)reg[1]);
                if(result==VP_GUEST_YIELDED){s->pc=pc;return report(s,result,start,0);}
                if(result!=UINT32_MAX)return report(s,result,start,0);
                break;
            }
            if(!found){UNSUP();}continue;
        }
        if(op==0x0f){
            NEED(1);uint8_t ext=im->image[pc++];
            if(ext==0x84||ext==0x85){NEED(4);int32_t delta=(int32_t)rd32(im->image+pc);pc+=4;
                if((ext==0x84)==s->zero&&!target(pc,delta,&pc)){FAULT();}continue;}
            if(ext==0xb7||ext==0xb6){NEED(1);uint8_t mod=im->image[pc++];Operand a;
                if(!operand(s,&pc,mod,rex,&a)){FAULT();}unsigned dst=((mod>>3)&7)|((rex&4)?8:0);
                uint64_t val=0;unsigned n=ext==0xb7?2:1;
                if(a.direct){if(ext==0xb6&&rex==0&&(mod&7)>=4){UNSUP();}val=reg[a.index]&((1u<<(n*8))-1);}
                else if(!get(s,a.addr,n,&val)){FAULT();}
                reg[dst]=val;continue;}
            UNSUP();
        }
        if(op==0x31||op==0x33||op==0x89||op==0x8b||op==0x8d||op==0x01||op==0x03||op==0x29||op==0x2b||op==0x39||op==0x3b||op==0x85||op==0x81||op==0x83||op==0xc7){
            NEED(1);uint8_t mod=im->image[pc++];Operand a,b={.direct=true,.index=((mod>>3)&7)|((rex&4)?8:0)};
            if(!operand(s,&pc,mod,rex,&a)){FAULT();}
            if(op==0x8d){if(a.direct){UNSUP();}reg[b.index]=a.addr&m;continue;}
            if(op==0x81||op==0x83||op==0xc7){
                unsigned group=(mod>>3)&7,len=op==0x83?1:4;
                // RIP-relative ADDR is relative to end of the whole instruction, including immediate.
                if(!a.direct&&(mod>>6)==0&&(mod&7)==5)a.addr+=len;
                NEED(len);uint64_t imm=(uint64_t)(int64_t)(len==1?(int8_t)im->image[pc]:(int32_t)rd32(im->image+pc));pc+=len;
                uint64_t old=0,v;if(op==0xc7){if(group!=0){UNSUP();}if(!write_op(s,a,bytes,imm)){FAULT();}continue;}
                if(!read_op(s,a,bytes,&old)){FAULT();}
                if(group==0)v=old+imm;else if(group==5||group==7)v=old-imm;else if(group==4)v=old&imm;else if(group==6)v=old^imm;else return report(s,VP_GUEST_UNSUPPORTED,start,0);
                v&=m;s->zero=v==0;if(group!=7&&!write_op(s,a,bytes,v)){FAULT();}continue;
            }
            Operand dst=a,src=b;
            if(op==0x33||op==0x8b||op==0x03||op==0x2b||op==0x3b){dst=b;src=a;}
            uint64_t y;if(!read_op(s,src,bytes,&y)){FAULT();}
            if(op==0x89||op==0x8b){if(!write_op(s,dst,bytes,y)){FAULT();}continue;}
            uint64_t x,v;if(!read_op(s,dst,bytes,&x)){FAULT();}
            if(op==0x31||op==0x33)v=x^y;else if(op==0x01||op==0x03)v=x+y;else if(op==0x85)v=x&y;else v=x-y;
            v&=m;s->zero=v==0;if(op!=0x39&&op!=0x3b&&op!=0x85&&!write_op(s,dst,bytes,v)){FAULT();}continue;
        }
        UNSUP();
#undef NEED
#undef FAULT
#undef UNSUP
    }
    s->pc=pc;return report(s,VP_GUEST_STEP_LIMIT,pc,0);
}
static VPGuestSession *create(const uint8_t *file,size_t size,uint32_t budget,VPGuestResult *r,bool interactive){
    VPGuestSession *s=calloc(1,sizeof(*s));if(!s){*r=(VPGuestResult){.status=VP_GUEST_BUDGET};return NULL;}
    if(interactive&&budget<=sizeof(*s)){free(s);*r=(VPGuestResult){.status=VP_GUEST_BUDGET};return NULL;}
    uint32_t st=load(file,size,interactive?budget-(uint32_t)sizeof(*s):budget,&s->im);
    *r=(VPGuestResult){.status=st,.image_bytes=s->im.size};
    if(st!=VP_GUEST_OK){vp_session_destroy(s);return NULL;}
    s->pc=s->im.entry;s->reg[4]=STACK_BASE+STACK_SIZE-32;
    if(!push(s,RET_SENTINEL)){vp_session_destroy(s);r->status=VP_GUEST_FAULT;return NULL;}
    for(size_t i=0;i<PIXELS;i++)s->frame[i]=0xff000000;
    return s;
}
VPGuestSession *vp_session_create(const uint8_t *file,size_t size,uint32_t budget,VPGuestResult *r){
    if(!r)return NULL;
    return create(file,size,budget,r,true);
}
#include "GuestDemo.inc"
VPGuestSession *vp_session_demo(uint32_t budget,VPGuestResult *r){return vp_session_create(demo_pe,sizeof(demo_pe),budget,r);}
void vp_session_destroy(VPGuestSession *s){if(s){free(s->im.image);free(s);}}
void vp_session_input(VPGuestSession *s,VPGuestPad pad,uint32_t milliseconds){
    if(!s)return;
    if(memcmp(&s->pad,&pad,sizeof(pad)))s->packet++;
    s->pad=pad;s->milliseconds=milliseconds;
}
size_t vp_session_frame(const VPGuestSession *s,uint32_t *rgba,size_t capacity){
    if(!s||!rgba||capacity<PIXELS)return 0;
    memcpy(rgba,s->frame,sizeof(s->frame));return PIXELS;
}
VPGuestResult vp_guest_run(const uint8_t *file,size_t size,uint32_t max_image,uint64_t steps){
    VPGuestResult r={0};VPGuestSession *s=create(file,size,max_image,&r,false);
    if(s){r=vp_session_step(s,steps);vp_session_destroy(s);}return r;
}
const char *vp_guest_status_name(uint32_t status){
    switch(status){
    case VP_GUEST_OK:return "Guest exited normally";
    case VP_GUEST_BAD_PE:return "Malformed or unsupported PE layout";
    case VP_GUEST_ARCH:return "Only Windows x64 is supported in this core";
    case VP_GUEST_BUDGET:return "Guest resource budget exceeded";
    case VP_GUEST_UNSUPPORTED:return "Unsupported guest instruction or Windows API";
    case VP_GUEST_FAULT:return "Guest address or call-depth fault";
    case VP_GUEST_STEP_LIMIT:return "Instruction slice budget exhausted";
    case VP_GUEST_YIELDED:return "Guest yielded a frame";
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
