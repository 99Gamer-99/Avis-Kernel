/* Flat SquashFS v4 subset. Uncompressed metadata may span multiple
 * blocks. All references are relative to the table, not to the ELF. */
struct cursor {
    const byte *table;
    unsigned size,header,offset,available;
};
static int advance(struct cursor *c) {
    if(c->available) return 1;
    unsigned next=c->header;
    if(c->offset) next+=2+c->offset;
    if(next>c->size || c->size-next<2) return 0;
    unsigned n=le16(c->table+next);
    if(n<=0x8000 || n>0xa000 || n-0x8000>c->size-next-2) return 0;
    c->header=next;
    c->offset=0;
    c->available=n-0x8000;
    return 1;
}
static int take(struct cursor *c,byte *body,unsigned n){
    while(n){
        if(!advance(c)) return 0;
        unsigned span=n<c->available?n:c->available;
        memcpy(body,c->table+c->header+2+c->offset,span);
        body+=span;
        c->offset+=span;
        c->available-=span;
        n-=span;
    }
    return 1;
}
static int finished(const struct cursor *c){
    return !c->available && c->size==c->header+2+c->offset;
}
static int expand_block(const byte *s,unsigned *at,unsigned limit,unsigned packed,
                        unsigned codec,byte *body,unsigned size){
    unsigned n=packed&0xffffff;
    if(*at>limit || !n || n>limit-*at || n>4096 || size>4096 || packed>>25) return 0;
    const byte *data=s+*at;
    *at+=n;
    if(packed>>24){
        if(n!=size) return 0;
        memcpy(body,data,n);
        return 1;
    }
    return codec==4?xz(data,n,body,size):inflate_block(data,n,body,size);
}
static int parse_large(const byte *s,unsigned end){
    unsigned count=le32(s+4),codec=le16(s+20);
    if(count<2 || count>MAX_NODES || count>sizeof ent/sizeof ent[0] ||
       le32(s+16)!=1 || (codec!=1 && codec!=4) || end<152) return 0;
    uint64_t it=le64(s+64),dt=le64(s+72),ids=le64(s+48),idx=le64(s+80);
    if(ids!=end-8 || le64(s+ids)!=ids-6 || le16(s+ids-6)!=0x8004 ||
       le32(s+ids-4)!=1000 || idx!=ids-14 || le64(s+idx)!=idx-18 ||
       le16(s+idx-18)!=0x8010 || le32(s+idx-4) ||
       it<96 || it>=dt || dt>=idx-18) return 0;
    const byte *fragment=s+idx-16;
    struct cursor inodes={s+it,dt-it,0,0,0},dirs={s+dt,idx-18-dt,0,0,0};
    byte record[32],tail[4096];
    unsigned used=0,at=96,seen=0,dir_bytes=0;
    byte *arena=mmap(NULL,MAX_OUTPUT,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
    if(arena==MAP_FAILED) return 0;
    root_id=count-1;
    for(int i=0;i<root_id;i++){
        if(!advance(&inodes)) return 0;
        struct entry *v=&ent[i];
        v->offset=inodes.offset;
        v->child=inodes.header;
        if(!take(&inodes,record,32) || le16(record)!=2 || le16(record+2)>0777 ||
           le32(record+4) || le32(record+12)!=(unsigned)i+1) return 0;
        v->mode=le16(record+2);
        v->kind=2;
        v->parent=-1;
        v->size=le32(record+28);
        if(v->size>MAX_BODY || v->size>MAX_OUTPUT-used) return 0;
        v->large=arena+used;
        used+=v->size;
        unsigned frag=le32(record+20);
        if(le32(record+24) || (v->size%4096?(frag!=0 || seen++):frag!=UINT32_MAX) ||
           le32(record+16)!=at) return 0;
        for(unsigned j=0;j<v->size/4096;j++){
            if(!take(&inodes,record,4) ||
               !expand_block(s,&at,it,le32(record),codec,v->large+4096*j,4096)) return 0;
        }
        if(v->size%4096) v->span=v->size%4096;
    }
    if(!seen || le64(fragment)!=at) return 0;
    for(int i=0;i<root_id;i++) if(ent[i].span) {
        struct entry *v=ent+i;
        if(!expand_block(s,&at,it,le32(fragment+8),codec,tail,v->span)) return 0;
        memcpy(v->large+v->size-v->span,tail,v->span);
    }
    if(at!=it || !advance(&inodes) ||
       le64(s+32)!=((uint64_t)inodes.header<<16|inodes.offset) ||
       !take(&inodes,record,32) || !finished(&inodes) || le16(record)!=1 ||
       le16(record+2)!=0755 || le32(record+4) || le32(record+12)!=count ||
       le32(record+16) || le32(record+20)!=2 || le16(record+26) ||
       le32(record+28)!=count+1) return 0;
    unsigned span=le16(record+24);
    int found=0;
    for(unsigned left=count-1;left;){
        if(!take(&dirs,record,12)) return 0;
        dir_bytes+=12;
        unsigned first=le32(record+8),block=le32(record+4),n=le32(record);
        if(n>=left || first<1 || first>=count) return 0;
        left-=n+1;
        for(unsigned k=0;k<=n;k++){
            if(!take(&dirs,record,8)) return 0;
            int j=(int)first-1+(int16_t)le16(record+2);
            unsigned length=1+le16(record+6);
            if(j<0 || j>=root_id || length>48 || le16(record+4)!=2) return 0;
            struct entry *v=ent+j;
            if(v->parent>=0 || le16(record)!=v->offset || block!=v->child ||
               !take(&dirs,(byte *)v->name,length) || !component((byte *)v->name,length)) return 0;
            for(int i=0;i<root_id;i++) if(ent[i].parent>=0 && !strcmp(v->name,ent[i].name)) return 0;
            v->parent=root_id;
            dir_bytes+=8+length;
            if(!strcmp(v->name,"AppRun")){
                if(!(v->mode&0100) || v->size<120 || memcmp(v->large,"\177ELF\2\1\1",7)) return 0;
                found=1;
            }
        }
    }
    return found && finished(&dirs) && dir_bytes+3==span;
}
