// Bind every host tool to its own serial output and status. The console
// prints one separator newline even when the tool already wrote one.
import std;
import os;

fn main() {
    let a = args();
    var serial: u8[>..] = [];
    assert(a.len == 2 && read_file(a[1],serial));
    let r = split(serial,"\navis> ");
    assert(r.len == 23);
    let entry = " /etc/passwd\navisqa:x:1000:1000:Avis QA:/:/bin/sh\n\nCikis 0";
    assert(r[1] == "run /whoami\navisqa\n\nCikis 0");
    assert(r[2] == "run /id\nuid=1000(avisqa) gid=1000(avisqa) groups=1000(avisqa)\n\nCikis 0");
    assert(r[3] == "run /uname -a\nAvis avis 0.1 Goose x86_64 GNU/Linux\n\nCikis 0");
    assert(r[4] == "run /wc /etc/passwd\n 1  2 37 /etc/passwd\n\nCikis 0");
    assert(r[5] == str("run /cat",entry));
    assert(r[6] == str("run /head",entry));
    assert(r[7] == str("run /tail",entry));
    assert(r[8] == "run /od -Ax -tx1 /etc/group\n000000 61 76 69 73 71 61 3a 78 3a 31 30 30 30 3a 0a\n00000f\n\nCikis 0");
    let fields = split(r[9],'\n');
    assert(fields.len == 11 && fields[0] == "run /stat /etc/group" && fields[1] == "  File: /etc/group");
    assert(fields[2] == "  Size: 15        ?Blocks: 8          IO Block: 4096   regular file");
    assert(fields[3] == "Device: 0,0?Inode: 10          Links: 1");
    assert(fields[4] == "Access: (0644/-rw-r--r--)  Uid: (    0/ UNKNOWN)   Gid: (    0/ UNKNOWN)");
    let epoch = ": 1970-01-01 00:00:00.000000000 +0000";
    assert(fields[5] == str("Access",epoch) && fields[6] == str("Modify",epoch) && fields[7] == str("Change",epoch));
    assert(fields[8] == " Birth: -" && fields[9] == "" && fields[10] == "Cikis 0");
    assert(r[10] == "run /test -f /etc/group\n\nCikis 0");
    assert(r[11] == "run /test -f /missing\n\nCikis 1");
    assert(r[12] == str("run /sort",entry));
    assert(r[13] == "run /readlink /lib\nusr/lib\n\nCikis 0");
    assert(r[14] == "run /realpath /etc/group\n/etc/group\n\nCikis 0");
    assert(r[15] == "run /du /etc\n8?/etc\n\nCikis 0");
    assert(r[16] == "run /cut -d: -f1 /etc/passwd\navisqa\n\nCikis 0");
    assert(r[17] == "run /nproc\n1\n\nCikis 0");
    assert(r[18] == "run /sleep 0.01\n\nCikis 0");
    assert(r[19] == "run /wc -c /etc/passwd\n37 /etc/passwd\n\nCikis 0");
    assert(r[20] == "run /wc -l /etc/passwd\n1 /etc/passwd\n\nCikis 0");
    assert(r[21] == "run /echo tamam\ntamam\n\nCikis 0");
    print("AVFS console OK, 21 command lines, 18 GNU tools, expected missing file status 1");
}
