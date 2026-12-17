/* One final zlib block. Count codes by length, reject over-subscribed
 * trees and decode canonical codes in their on-wire order. */
struct huff {
    unsigned count[16], symbols[288];
};
static int table(struct huff *h, const byte *width, unsigned n, int lengths) {
    unsigned free_slots=1, k=0;
    memset(h,0,sizeof *h);
    if(n>288) return 0;
    for(unsigned len=1;len<=15;len++){
        for(unsigned i=0;i<n;i++) if(width[i]==len) {
            h->symbols[k++]=i;
            h->count[len]++;
        }
        free_slots*=2;
        if(h->count[len]>free_slots) return 0;
        free_slots-=h->count[len];
    }
    return !free_slots || (!lengths && k==1 && h->count[1]==1);
}
static unsigned symbol(struct bits *s,const struct huff *h) {
    unsigned first=0,code=0,at=0;
    for(unsigned len=1;len<=15;len++){
        code=2*code+bits(s,1);
        if(code-first<h->count[len]) return h->symbols[at+(code-first)];
        at+=h->count[len];
        first=(first+h->count[len])*2;
    }
    s->error=1;
    return 999;
}
static int trees(struct bits *s,struct huff *lit,struct huff *dist) {
    unsigned type=bits(s,3);
    byte tree[320]={0};
    if(type==3) {
        for(unsigned i=0;i<288;i++) tree[i]=i<144?8:i<256?9:i<280?7:8;
        memset(tree+288,5,32);
        return table(lit,tree,288,0) && table(dist,tree+288,32,0);
    }
    if(type!=5) return 0;
    unsigned nl=257+bits(s,5);
    unsigned nd=1+bits(s,5);
    unsigned nc=4+bits(s,4);
    if(nl>286 || nd>30) return 0;
    const byte order[]={16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15};
    byte widths[19]={0};
    for(unsigned i=0;i<nc;i++) widths[order[i]]=bits(s,3);
    struct huff lengths;
    if(!table(&lengths,widths,19,1)) return 0;
    for(unsigned i=0;i<nl+nd;){
        unsigned v=symbol(s,&lengths);
        if(s->error) return 0;
        if(v<16){ tree[i++]=v; continue; }
        if(v==16 && !i) return 0;
        unsigned repeat=v==18?11+bits(s,7):3+bits(s,v==16?2:3);
        if(repeat>nl+nd-i) return 0;
        memset(tree+i,v==16?tree[i-1]:0,repeat);
        i+=repeat;
    }
    return !s->error && tree[256] && table(lit,tree,nl,0) && table(dist,tree+nl,nd,0);
}
