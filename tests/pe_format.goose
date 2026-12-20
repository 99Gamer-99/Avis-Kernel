// Exercise the documented Avis console profile on one locally linked PE32+.
// Generate independent, single-field changes. The VM must stop before entry.
import std;
import os;

var original: u8[>..] = [];
fn field(at: i64, width: i64) -> i64 {
    var v = 0;
    for i in width { v |= (original[at+i] as i64) << (i*8); }
    return v;
}

fn trial(label: const u8[:], code: i64, at: i64, n: i64, value: i64) {
    assert(field(at,n) != value);
    var data: u8[>..] = [];
    data.resize(original.len,0);
    for i in original.len { data[i] = original[i]; }
    for j in n { data[at+j] = (value >> (8*j) & 255) as u8; }
    let path = str(args()[1],"/",label);
    assert(!file_exists(path) && write_file_atomic(path,data));
    print(label," ",code);
}

fn main() {
    assert(args().len == 2 && read_file("build/merhaba.exe",original));
    let pe = field(60,4);
    let opt = pe+24;
    let text = opt+240;
    let ro = text+40;
    let raw = field(ro+20,4);
    let rva = field(ro+12,4);
    let desc = raw+field(opt+120,4)-rva;
    let names = raw+field(desc,4)-rva;
    let iat = raw+field(desc+16,4)-rva;
    let dll = raw+field(desc+12,4)-rva;
    let symbol = raw+field(names,4)-rva+2;
    assert(field(pe,4) == 0x4550 && field(pe+6,2) == 3);
    assert(field(opt+212,4) == 32 && field(opt+124,4) == 40);
    assert(original[dll] == 'K' && original[symbol] == 'E');
    trial("dos",60,0,1,0);
    trial("signature",60,pe,1,0);
    trial("offset",60,60,4,original.len);
    trial("magic",60,opt,2,0);
    trial("machine",61,pe+4,2,0x14c);
    trial("pe32",61,opt,2,0x10b);
    trial("subsystem",61,opt+68,2,2);
    trial("nx",61,opt+70,2,0);
    trial("section-alignment",61,opt+32,4,512);
    trial("file-alignment",61,opt+36,4,256);
    trial("directory-count",61,opt+108,4,15);
    trial("exports",62,opt+112,4,4096);
    trial("relocations",62,opt+112+8*5,4,4096);
    trial("tls",62,opt+112+8*9,4,4096);
    trial("delay-imports",62,opt+112+8*13,4,4096);
    trial("empty-sections",63,pe+6,2,0);
    trial("section-limit",63,pe+6,2,17);
    trial("header",63,opt+60,4,0);
    trial("image-limit",63,opt+56,4,0x101000);
    trial("virtual-size",64,text+8,4,0);
    trial("section-order",64,ro+12,4,4096);
    trial("file-size",64,text+16,4,511);
    trial("file-position",64,ro+20,4,original.len);
    trial("file-overlap",64,ro+20,4,field(text+20,4));
    trial("code-permissions",65,text+36,4,0xe0000020);
    trial("data-permissions",65,ro+36,4,0);
    trial("entry-data",66,opt+16,4,rva);
    trial("entry-padding",66,opt+16,4,4096+field(text+8,4));
    trial("image-size",66,opt+56,4,field(opt+56,4)+4096);
    trial("directory-size",67,opt+124,4,20);
    trial("directory-rva",67,opt+120,4,4096);
    trial("extra-descriptor",67,desc+20,1,1);
    trial("dll",67,dll,1,88);
    trial("symbol",67,symbol,1,88);
    trial("table-size",67,opt+212,4,40);
    trial("table-rva",67,opt+208,4,rva);
    trial("table-end",67,iat+24,1,1);
    trial("names-end",67,names+24,1,1);
    trial("table-entry",67,iat,4,0);
    trial("names-rva",67,desc,4,4096);
}
