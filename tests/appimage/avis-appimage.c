/* Static test client. Extract two bounded SquashFS profiles.
 * No mount, dlopen, shell, subprocess helper or execution of the outer ELF. */
#include <stdint.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/mman.h>

typedef unsigned char byte;
enum { LIMIT=16384, BLOCK=448, FILES=6, TOTAL=1024 };
enum { MAX_INPUT=2097152, MAX_NODES=31, MAX_BODY=2097152, MAX_OUTPUT=4194304 };
static int root_id=5;
static byte *image;
static struct entry {
    char name[49];
    int kind, mode, parent, done;
    unsigned size, offset, child, span;
    byte body[BLOCK+1];
    byte *large;
} ent[32];

static unsigned le16(const byte *p) { return p[0]+256u*p[1]; }
static unsigned le32(const byte *p) { return le16(p)+(le16(p+2)<<16); }
static uint64_t le64(const byte *p) { return le32(p)+((uint64_t)le32(p+4)<<32); }

struct bits { const byte *src; unsigned pos, end; int error; };
static unsigned bits(struct bits *s, unsigned n) {
    unsigned v=0;
    for(unsigned i=0;i<n;i++) {
        if(s->pos>=s->end) { s->error=1; return 0; }
        unsigned b=s->pos++;
        v|=((s->src[b/8]>>(b%8))&1u)<<i;
    }
    return v;
}
#include "deflate.h"
#include "xz.h"
static int inflate_block(const byte *p,unsigned len,byte *out,unsigned size) {
    if(len<8 || len>4096 || p[0]!=120 || (p[1]&32) || (256*p[0]+p[1])%31) return 0;
    struct bits s={p,16,(len-4)*8,0};
    struct huff lit,dist;
    if(!trees(&s,&lit,&dist)) return 0;
    unsigned n=0;
    while(!s.error) {
        unsigned v=symbol(&s,&lit);
        if(v==256) break;
        if(v<256) {
            if(n>=size) return 0;
            out[n++]=v;
            continue;
        }
        if(v>285) return 0;
        unsigned a=v-257;
        unsigned k=a<8?0:a/4-1;
        unsigned count=a==28?258:(a<8?3+a:3+((4+(a&3))<<k)+bits(&s,k));
        unsigned d=symbol(&s,&dist);
        if(d>=30) return 0;
        k=d<4?0:d/2-1;
        unsigned back=d<4?d+1:1+((2+(d&1))<<k)+bits(&s,k);
        if(back>n || count>size-n) return 0;
        while(count--) { out[n]=out[n-back]; ++n; }
    }
    if(s.error || n!=size || (s.pos+7)/8!=len-4) return 0;
    unsigned a=1,b=0;
    for(unsigned i=0;i<n;i++) { a=(a+out[i])%65521; b=(b+a)%65521; }
    return ((b<<16)|a)==__builtin_bswap32(le32(p+len-4));
}
static int component(const byte *p,unsigned n) {
    return n && n<=48 && !memchr(p,0,n) && !memchr(p,'/',n)
        && !(p[0]=='.' && (n==1 || (n==2 && p[1]=='.')));
}
#include "large.h"
static int parse(size_t len) {
    if(len<4096+96 || len>MAX_INPUT || memcmp(image,"\177ELF\2\1\1",7) ||
       memcmp(image+8,"AI\2",3) || le16(image+16)!=2 || le16(image+18)!=62 ||
       le64(image+32)!=64 || le64(image+40) || le16(image+52)!=64 ||
       le16(image+54)!=56 || le16(image+56)!=1 || le32(image+64)!=1 ||
       le64(image+72)!=0 || le64(image+96)<120 || le64(image+96)>4096) return 0;
    const byte *s=image+4096;
    size_t end=len-4096;
    if(memcmp(s,"hsqs",4) || le32(s+12)!=4096 || le16(s+22)!=12 ||
       le16(s+26)!=1 || le32(s+28)!=4 || le64(s+40)!=end ||
       le64(s+56)!=UINT64_MAX || le64(s+88)!=UINT64_MAX) return 0;
    if(le16(s+24)==0xa01) return parse_large(s,end);
    if(len>LIMIT || le32(s+4)!=FILES || le32(s+16) || le16(s+20)!=1 ||
       le16(s+24)!=0xa11 || le64(s+80)!=UINT64_MAX) return 0;
    uint64_t it=le64(s+64),dt=le64(s+72),ids=le64(s+48);
    if(it<96 || it>=end || dt>=end || dt<=it+2 || ids!=end-8 || ids<dt+9 ||
       le64(s+ids)!=ids-6 || le16(s+ids-6)!=0x8004 || le32(s+ids-4)!=1000 ||
       dt-it-2>8192 || ids-dt-8>8192 ||
       le16(s+it)!=(0x8000|(dt-it-2)) || le16(s+dt)!=(0x8000|(ids-dt-8))) return 0;

    unsigned off=it+2, total=0, block=96;
    for(unsigned i=0;i<FILES;i++) {
        if(off+24>dt) return 0;
        const byte *p=s+off;
        struct entry *v=ent+i;
        v->offset=off-it-2;
        v->kind=le16(p); v->mode=le16(p+2);
        if(le32(p+4) || le32(p+12)!=i+1 || v->mode>0777) return 0;
        v->parent=-1;
        if(v->kind==1) {
            if(off+32>dt || le32(p+16)!=0 || le16(p+24)<15) return 0;
            v->child=le16(p+26); v->span=le16(p+24)-3;
            off+=32;
        } else if(v->kind==2) {
            if(off+36>dt || le32(p+16)!=block || le32(p+20)!=0xffffffff || le32(p+24)) return 0;
            unsigned packed=le32(p+32);
            v->size=le32(p+28);
            if(v->size>BLOCK || packed>it-block ||
               !inflate_block(s+block,packed,v->body,v->size)) return 0;
            block+=packed;
            off+=36;
        } else if(v->kind==3) {
            v->size=le32(p+20);
            /* The exact target must be a validated regular sibling below.
             * Prohibit embedded NULs so strcmp sees the entire target. */
            if(le32(p+16)!=1 || !v->size || v->size>48 || v->size>dt-off-24 ||
               memchr(p+24,0,v->size)) return 0;
            memcpy(v->body,p+24,v->size);
            off+=24+v->size;
        } else return 0;
        total+=v->size;
        if(total>TOTAL) return 0;
    }
    if(off!=dt || block!=it || ent[5].kind!=1 || le64(s+32)!=ent[5].offset) return 0;
    for(int i=5;i>=0;i--) {
        struct entry *v=ent+i;
        if(v->kind!=1) continue;
        if(v->child+v->span>ids-dt-8 || (i!=5 && v->parent!=5)) return 0;
        const byte *p=s+dt+2+v->child,*stop=p+v->span;
        if(le32(p)>=FILES || le32(p+4) || le32(p+8)!=1) return 0;
        unsigned num=le32(p)+1;
        p+=12;
        while(num--) {
            if(stop-p<8) return 0;
            unsigned j=le16(p+2),n=le16(p+6)+1;
            if(j>=5 || j==(unsigned)i || ent[j].parent!=-1 || le16(p)!=ent[j].offset ||
               le16(p+4)!=(unsigned)ent[j].kind || n>stop-p-8 || !component(p+8,n)) return 0;
            memcpy(ent[j].name,p+8,n);
            for(int q=0;q<5;q++) if(ent[q].parent==i && !strcmp(ent[j].name,ent[q].name)) return 0;
            ent[j].parent=i;
            p+=8+n;
        }
        if(p!=stop) return 0;
    }
    int found=0;
    for(int i=0;i<5;i++) {
        struct entry *v=ent+i;
        if(v->parent<0 || (v->parent!=5 && (v->kind==1 || ent[v->parent].parent!=5))) return 0;
        if(v->kind==3) {
            int ok=0;
            for(int q=0;q<5;q++)
                if(ent[q].kind==2 && ent[q].parent==v->parent && !strcmp(ent[q].name,(char *)v->body)) ok=1;
            if(!ok) return 0;
        }
        if(v->parent==5 && !strcmp(v->name,"AppRun")) {
            if(v->kind!=2 || !(v->mode&0100) || v->size<120 || memcmp(v->body,"\177ELF\2\1\1",7)) return 0;
            found=1;
        }
    }
    return found;
}

static int unpack(int fds[32]) {
    for(int kind=1; kind<=3; ++kind) for(int i=0;i<root_id;i++) {
        struct entry *v=ent+i;
        if(kind!=v->kind) continue;
        int dir=fds[v->parent];
        if(dir<0) return 0;
        if(kind==1) {
            if(mkdirat(dir,v->name,0700)) return 0;
            v->done=1;
            fds[i]=openat(dir,v->name,O_DIRECTORY|O_CLOEXEC);
            if(fds[i]<0) return 0;
        } else if(kind==2) {
            int fd=openat(dir,v->name,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC,v->mode&0700);
            if(fd<0) return 0;
            v->done=1;
            int ok=write(fd,v->large?v->large:v->body,v->size)==v->size;
            if(close(fd) || !ok) return 0;
        } else {
            if(symlinkat((char *)v->body,dir,v->name)) return 0;
            v->done=1;
        }
    }
    return 1;
}
static int error(const char *msg) {
    write(2,msg,strlen(msg));
    return 1;
}
int main(int argc,char **argv) {
    if(argc<2 || argc>16) return error("usage: avis-appimage image [arg]\n");
    int file=openat(AT_FDCWD,argv[1],O_RDONLY);
    if(file<0) return error("open error\n");
    image=mmap(NULL,MAX_INPUT+1,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
    if(image==MAP_FAILED) return error("image memory error\n");
    size_t len=0;
    while(len<MAX_INPUT+1) {
        ssize_t r=read(file,image+len,MAX_INPUT+1-len);
        if(r<0) { close(file); return error("read error\n"); }
        if(!r) break;
        len+=r;
    }
    if(close(file)) return error("close error\n");
    if(len>=11 && !memcmp(image+8,"AI\1",3)) return error("Type 1 unsupported\n");
    if(len>=4192 && !memcmp(image+4096,"hsqs",4) && le16(image+4116)!=1 &&
       !(le16(image+4116)==4 && le16(image+4120)==0xa01))
        return error("unsupported SquashFS codec\n");
    if(!parse(len)) return error("invalid AppImage\n");
    if(munmap(image,MAX_INPUT+1)) return error("image release error\n");
    int dirs[32];
    memset(dirs,-1,sizeof dirs);
    char root[80],app[100],envbuf[100];
    int status=1,rc=-1;
    for(int i=0;i<8;++i) {
        snprintf(root,sizeof root,"tmp/avis-appimage-%d-%d",getpid(),i);
        if(!mkdirat(AT_FDCWD,root,0700)) { rc=0; break; }
    }
    if(rc) return error("mkdir error\n");
    dirs[root_id]=openat(AT_FDCWD,root,O_DIRECTORY|O_CLOEXEC);
    if(dirs[root_id]>=0 && unpack(dirs)) {
        snprintf(app,sizeof app,"%s/AppRun",root);
        snprintf(envbuf,sizeof envbuf,"APPDIR=%s",root);
        char *env[]={envbuf,"LANG=C",NULL};
        pid_t pid=fork();
        if(pid==0) {
            argv[1]=app;
            execve(app,argv+1,env);
            _exit(126);
        }
        int s;
        if(pid>0 && waitpid(pid,&s,0)==pid) {
            status=WIFSIGNALED(s)?128+WTERMSIG(s):WEXITSTATUS(s);
            if(status==126) error("exec error\n");
        } else error("fork/wait error\n");
    } else error("extract error\n");
    int fail=0;
    for(int kind=3;kind>0;--kind) for(int i=root_id-1;i>=0;--i) {
        struct entry *v=ent+i;
        if(v->kind!=kind || !v->done) continue;
        if(dirs[i]>=0 && close(dirs[i])) fail=1;
        if(unlinkat(dirs[v->parent],v->name,kind==1?AT_REMOVEDIR:0)) fail=1;
    }
    if(dirs[root_id]>=0 && close(dirs[root_id])) fail=1;
    if(unlinkat(AT_FDCWD,root,AT_REMOVEDIR)) fail=1;
    if(fail) return error("cleanup error\n");
    return status;
}
