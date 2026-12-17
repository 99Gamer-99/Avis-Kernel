/* Single-block XZ profile for SquashFS. One independent LZMA2 chunk,
 * lc=3, lp=0, pb=2. A new dictionary and probability model per block. */
static uint32_t crc32(const byte *p,unsigned n) {
    uint32_t c=~0u;
    while(n--){
        c^=*p++;
        for(int k=0;k<8;k++) c=(c>>1)^((0u-(c&1))&0xedb88320u);
    }
    return ~c;
}
struct range {
    const byte *p,*end;
    uint32_t range,code;
    int error;
};
static void normalize(struct range *d) {
    if(d->range<0x1000000){
        if(d->p==d->end){ d->error=1; return; }
        d->range<<=8;
        d->code=(d->code<<8)|*d->p++;
    }
}
typedef uint16_t prob;
static unsigned decision(struct range *d,prob *p) {
    normalize(d);
    uint32_t boundary=(d->range>>11)*(*p);
    if(d->code<boundary){
        d->range=boundary;
        *p+=(2048-*p)>>5;
        return 0;
    }
    d->code-=boundary;
    d->range-=boundary;
    *p-=*p>>5;
    return 1;
}
static unsigned tree_bits(struct range *d,prob *p,unsigned n,int reverse) {
    unsigned x=1,result=0;
    for(unsigned i=0;i<n;i++) {
        unsigned bit=decision(d,p+x);
        x=x*2+bit;
        result|=bit<<(reverse?i:n-i-1);
    }
    return result;
}
struct length_model { prob choice[2],low[4][8],mid[4][8],high[256]; };
static unsigned length_code(struct range *d,struct length_model *m,unsigned pos) {
    if(!decision(d,m->choice)) return 2+tree_bits(d,m->low[pos],3,0);
    if(!decision(d,m->choice+1)) return 10+tree_bits(d,m->mid[pos],3,0);
    return 18+tree_bits(d,m->high,8,0);
}
struct model {
    prob match[12][4],rep[12],g0[12],g1[12],g2[12],tiny[12][4];
    prob lit[8][768],slot[4][64],extra[10][32],align[16];
    struct length_model length,repeat;
};
static int lzma(const byte *p,unsigned len,byte *out,unsigned size) {
    if(len<5 || p[0]) return 0;
    struct range d={p+5,p+len,~0u,__builtin_bswap32(le32(p+1)),0};
    struct model m;
    const prob init=1024;
    for(unsigned i=0;i<sizeof m;i+=sizeof init) memcpy((byte *)&m+i,&init,sizeof init);
    unsigned state=0,back[4]={1,1,1,1},i=0;
    while(!d.error && i<size){
        unsigned pos=i&3;
        if(!decision(&d,&m.match[state][pos])){
            unsigned context=i?out[i-1]>>5:0;
            unsigned v=1;
            if(state>=7) {
                if(back[0]>i) return 0;
                unsigned byte=out[i-back[0]];
                while(v<256){
                    unsigned wanted=(byte>>7)&1;
                    byte<<=1;
                    unsigned bit=decision(&d,m.lit[context]+256+256*wanted+v);
                    v=v*2+bit;
                    if(bit!=wanted) break;
                }
            }
            while(v<256) v=2*v+decision(&d,m.lit[context]+v);
            out[i++]=(byte)v;
            state=state<4?0:state<10?state-3:state-6;
            continue;
        }
        unsigned n=0;
        if(decision(&d,m.rep+state)){
            if(!decision(&d,m.g0+state)){
                if(!decision(&d,&m.tiny[state][pos])) n=1;
            } else {
                unsigned j=decision(&d,m.g1+state)?2+decision(&d,m.g2+state):1;
                unsigned recent=back[j];
                while(j){back[j]=back[j-1]; --j;}
                back[0]=recent;
            }
            if(!n) n=length_code(&d,&m.repeat,pos);
            state=state<7?(n==1?9:8):11;
        } else {
            n=length_code(&d,&m.length,pos);
            state=state<7?7:10;
            unsigned slot=tree_bits(&d,m.slot[n<6?n-2:3],6,0);
            unsigned distance=slot;
            if(slot>=4){
                if(slot>23) return 0; /* this profile has a 4 KiB dictionary */
                unsigned k=slot/2-1;
                distance=(2+(slot&1))<<k;
                if(slot<14) distance+=tree_bits(&d,m.extra[slot-4],k,1);
                else {
                    for(unsigned j=k;j>4;j--){
                        normalize(&d);
                        d.range>>=1;
                        if(d.code>=d.range){d.code-=d.range; distance+=1u<<(j-1);}
                    }
                    distance+=tree_bits(&d,m.align,4,1);
                }
            }
            for(int j=3;j>0;j--) back[j]=back[j-1];
            back[0]=distance+1;
        }
        if(n>size-i || back[0]>i) return 0;
        while(n--){out[i]=out[i-back[0]]; ++i;}
    }
    normalize(&d);
    return !d.error && !d.code && d.p==d.end && i==size;
}
static int index_number(const byte **at,const byte *end,unsigned expected){
    do {
        byte b=(expected&127)|(expected>127?128:0);
        if(*at==end || *(*at)++!=b) return 0;
        expected>>=7;
    } while(expected);
    return 1;
}
static int xz(const byte *p,unsigned len,byte *out,unsigned size){
    static const byte stream[]={0xfd,55,122,88,90,0,0,1};
    static const byte block[]={2,0,0x21,1,0,0,0,0};
    if(!size || size>4096 || len<56 || len>4096 || len%4 ||
       memcmp(p,stream,8) || crc32(p+6,2)!=le32(p+8) ||
       memcmp(p+12,block,8) || crc32(p+12,8)!=le32(p+20)) return 0;
    const byte *foot=p+len-12;
    if(le32(foot+8)!=0x5a590100 || crc32(foot+4,6)!=le32(foot) || le32(foot+4)>2) return 0;
    unsigned index_size=4*(1+le32(foot+4));
    if(index_size<8) return 0;
    const byte *index=foot-index_size;
    if(le16(index)!=256 || crc32(index,index_size-4)!=le32(foot-4)) return 0;
    unsigned plain=1+256*p[25]+p[26];
    if(plain!=size) return 0;
    unsigned start=0,packed=0;
    if(p[24]==1){ start=27; packed=plain; }
    else if(p[24]==0xe0 && p[29]==0x5d){ start=30; packed=1+256*p[27]+p[28]; }
    else return 0;
    unsigned end=start+packed+1;
    if(((end+3)&~3u)+4!=(unsigned)(index-p)) return 0;
    for(unsigned j=end-1;j<(unsigned)(index-p)-4;j++) if(p[j]) return 0;
    const byte *field=index+2;
    if(!index_number(&field,foot-4,end-8) || !index_number(&field,foot-4,size)) return 0;
    while(field<foot-4) if(*field++) return 0;
    if(start==27) memcpy(out,p+start,size);
    else if(!lzma(p+start,packed,out,size)) return 0;
    return crc32(out,size)==le32(index-4);
}
