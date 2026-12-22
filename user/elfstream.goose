// Stream ELF64 and SquashFS 4 directly from a read-only guest descriptor.
extern fn pk_open() -> i64;
extern fn pk_seek(fd: i64, pos: i64, origin: i64) -> i64;
extern fn pk_read(fd: i64, dst: u8&, n: i64) -> i64;
extern fn pk_write(fd: i64, src: const u8&, n: i64) -> i64;
extern fn pk_exec(src: const u8&, argv: i64, n: i64) -> i64;
var fd: i64;
var length: i64;
var base: i64;
var extent: i64;
let IMAGE = 16*1048576;
fn say(s: const u8[:]) { pk_write(1,s[0],s.len); }
fn number(n: i64) {
    var buf: u8[24] = [0;24];
    var i = buf.len;
    var v = n;
    while true {
        i -= 1;
        buf[i] = (48+v%10) as u8;
        v /= 10;
        if v == 0 { break; }
    }
    say(buf[i..buf.len]);
}
fn le(a: const u8[:], pos: i64, width: i64) -> i64 {
    var v = 0 as u64;
    for i in width { v |= (a[pos+i] as u64) << (8*i); }
    return v as i64;
}
fn read_at(pos: i64, out: u8[:]) -> bool {
    if pos < 0 || pos > extent-out.len || pk_seek(fd,base+pos,0) != base+pos { return false; }
    var i = 0;
    while i < out.len {
        let n = pk_read(fd,out[i],out.len-i);
        if n <= 0 || n > out.len-i { return false; }
        i += n;
    }
    return true;
}
// Ignore debug information, signatures and other tails outside execution
// ranges. The kernel still checks the complete in-memory candidate.
fn needed(header: const u8[:], total: i64) -> i64 {
    if header.len < 64 || le(header,0,4) != 0x464c457f || le(header,4,2) != 258 ||
       le(header,18,2) != 62 || le(header,54,2) != 56 { return -1; }
    let off = le(header,32,8);
    let count = le(header,56,2);
    if off < 64 || count == 0 || count > 32 || off > header.len-56*count { return -1; }
    var end = off+56*count;
    for i in count {
        let h = off+56*i;
        let tag = le(header,h,4);
        if tag != 1 && tag != 3 { continue; }
        let pos = le(header,h+8,8);
        let size = le(header,h+32,8);
        if size < 0 || pos < 0 || pos > total-size { return -1; }
        if size > 0 && pos+size > end { end = pos+size; }
    }
    return end;
}
fn launch(file: const u8[:], args: i64) -> i64 {
    let result = pk_exec(file[0],args,file.len);
    say("ELF errno ");
    number(-result);
    say("\n");
    return 126;
}
var vector: i64;

fn open_input(args: i64) -> i64 {
    vector = args;
    fd = pk_open();
    if fd < 0 { return 9; }
    length = pk_seek(fd,0,2);
    if length < 64 { return 8; }
    extent = length;
    // Unsupported AppImage versions may arrive via the plain ELF path.
    // Never dispatch their ELF stub as an ordinary program.
    var ident: u8[11] = [0;11];
    if !read_at(0,ident) { return 5; }
    if le(ident,8,2) == 0x4941 && ident[10] != 2 {
        say("AppImage header error\n");
        return 64;
    }
    return 0;
}
