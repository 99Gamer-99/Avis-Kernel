// Create a new QEMU image in a private build directory. No disk devices.
// Sector 0 is the BIOS loader, sector 1 the geometry tag, 2..769 the boot
// payload. Only the two AD03 banks at 2048..32767 are exposed to Avis.
import std;
import os;

let sector = 512;
let bank_sectors = 15360;
let bank_bytes = bank_sectors*sector;
let start = 2048*sector;
let metadata = 33*sector;

fn write_le(d: u8[:], at: i64, v: i64, width: i64) {
    assert(width >= 1 && width <= 8 && v >= 0);
    var x = v;
    for j in width { d[at+j] = (x & 255) as u8; x >>= 8; }
    assert(x == 0);
}

fn word(d: const u8[:], at: i64) -> i64 {
    var v = 0;
    for j in 4 { v += (d[at+j] as i64) << (8*j); }
    return v;
}

fn copy_bytes(dst: u8[:], at: i64, src: const u8[:]) {
    assert(at >= 0 && at <= dst.len && src.len <= dst.len-at);
    for i in src.len { dst[at+i] = src[i]; }
}

fn checksum(previous: u32, data: const u8[:]) -> u32 {
    var x = ~previous;
    for i in data.len {
        x ^= data[i];
        for j in 8 {
            x = if (x & 1) == 0 { x >> 1 } else { (x >> 1) ^ 0xedb88320 };
        }
    }
    return ~x;
}

fn add_entry(bank: u8[:], id: i64, at: i64, label: const u8[:], bytes: const u8[:], mode: i64) -> i64 {
    assert(id > 0 && id <= 32 && label.len > 0 && label.len <= 48);
    let k = id*sector;
    bank[k] = 1;
    bank[k+2] = label.len as u8;
    write_le(bank,k+6,mode,2);
    write_le(bank,k+8,1000,2);
    write_le(bank,k+10,1000,2);
    bank[k+12] = id as u8;
    bank[k+13] = 1;
    copy_bytes(bank,k+16,label);
    write_le(bank,k+64,bytes.len,8);
    write_le(bank,k+72,at/sector,8);
    copy_bytes(bank,at,bytes);
    let end = at + ((bytes.len+511)/sector)*sector;
    write_le(bank,k+80,checksum(0,bank[at..end]),4);
    return end;
}

fn seed(bank: u8[:], elf: const u8[:], pe: const u8[:], login: bool) {
    copy_bytes(bank,0,"AD03");
    bank[4] = 3;
    bank[5] = 33;
    write_le(bank,8,493,2);
    write_le(bank,10,1000,2);
    write_le(bank,12,1000,2);
    write_le(bank,16,15,8);
    write_le(bank,24,1,8);
    write_le(bank,40,bank_sectors,8);
    let msg = "Avis | help\nrun /selam 42\nwin /merhaba.exe\nwrite /not ilk\ncat /not\n";
    let a = add_entry(bank,1,metadata,"oku",msg,420);
    let b = add_entry(bank,2,a,"selam",elf,493);
    let end = add_entry(bank,3,b,"merhaba.exe",pe,493);
    if login {
        // Only a fresh image contains the unclaimed, binary enrolment record.
        var blank: u8[896] = [0;896];
        copy_bytes(blank,0,"AVSET01");
        let next = add_entry(bank,4,end,".avis-account",blank,384);
        var curl: u8[>..] = [];
        assert(read_file("build/net/curl",curl) && word(curl,0) == 0x464c457f);
        write_le(bank,16,63,8);
        assert(add_entry(bank,5,next,"curl",curl,493) <= bank.len);
    }
    assert(end <= bank.len);
    let value = checksum(checksum(0,bank[0..32]),bank[36..metadata]);
    write_le(bank,32,value,4);
}

fn main() {
    let a = args();
    let login = a.len == 3 && a[2] == "--login";
    assert((a.len == 2 || login) && !file_exists(a[1]));
    var boot: u8[>..] = [];
    var kernel: u8[>..] = [];
    var sh: u8[>..] = [];
    var elf: u8[>..] = [];
    var pe: u8[>..] = [];
    assert(read_file("build/system-boot.bin",boot) && boot.len == 512 && boot[510] == 85 && boot[511] == 170);
    assert(read_file("build/avis-hd",kernel) && kernel.len >= 8192);
    assert(read_file(if login { "build/avis-login" } else { "build/avis-sh" },sh) && sh.len > 0 && word(sh,0) == 0x464c457f);
    assert(read_file("build/hello-static",elf) && word(elf,0) == 0x464c457f);
    assert(read_file("build/merhaba.exe",pe) && pe[0] == 'M' && pe[1] == 'Z');
    var off = 0;
    while off <= 8192-32 && word(kernel,off) != 0x1badb002 { off += 4; }
    assert(off <= 8192-32 && word(kernel,off+4) == 65536);
    assert(word(kernel,off+8) + 65536 + 0x1badb002 == 0x100000000);
    let base = word(kernel,off+16);
    let end = word(kernel,off+20);
    let bss = word(kernel,off+24);
    let entry = word(kernel,off+28);
    assert(base == 0x100000 && word(kernel,off+12) == base+off);
    assert(base <= entry && entry < end && end-base <= kernel.len && end <= bss && bss <= 0x200000);
    let before_sh = ((kernel.len+511)/sector)*sector;
    let count = (before_sh+sh.len+511)/sector;
    assert(count > 0 && count <= 768);
    var image: u8[>..] = [];
    image.resize(32768*sector,0);
    copy_bytes(image,0,boot);
    write_le(image,480,count,4);
    write_le(image,484,end-base,4);
    write_le(image,488,bss,4);
    write_le(image,492,entry,4);
    write_le(image,496,0x10000+before_sh,4);
    write_le(image,500,sh.len,4);
    copy_bytes(image,sector,"AVISHD01");
    write_le(image,sector+8,2048,4);
    write_le(image,sector+12,2*bank_sectors,4);
    if login { copy_bytes(image,sector+16,"AVLGN001"); }
    copy_bytes(image,2*sector,kernel);
    copy_bytes(image,2*sector+before_sh,sh);
    seed(image[start..start+bank_bytes],elf,pe,login);
    for j in bank_bytes { image[start+bank_bytes+j] = image[start+j]; }
    assert(write_file_atomic(a[1],image));
    print("Avis BIOS image, ",count," boot sectors, AD03 2 x ",bank_sectors," sectors");
}
