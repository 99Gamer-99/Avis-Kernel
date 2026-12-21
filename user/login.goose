// Optional PID 1 for an Avis BIOS account image. The name belongs to uid 1000.
// No factory password. Only the complete binary marker can start enrolment.
import shell;
import wifi;

extern fn crypto_wipe(data: u8&, size: i64);
extern fn login_kdf(key: u8&, password: const u8&, n: i64, salt: const u8&) -> i64;
extern fn seal_profiles(record: u8&, profiles: const u8&, key: const u8&);
extern fn open_profiles(record: const u8&, profiles: u8&, key: const u8&) -> i64;

fn wipe(data: u8[:]) {
    if data.len > 0 { crypto_wipe(data[0],data.len); }
}

fn ask(label: const u8[:], out: u8[:], secret: bool) -> i64 {
    print_bytes(label);
    let n = sh_call(if secret { 0x415c } else { 0 },0,sh_ptr(out[0]),out.len,0);
    if n == 0 { return -1; }
    if n < 0 { return n; }
    if n > out.len || out[n-1] != 10 { return -5; }
    out[n-1] = 0;
    return n-1;
}

fn valid_name(name: const u8[:]) -> bool {
    if name.len < 1 || name.len > 32 { return false; }
    for i in name.len {
        let x = name[i];
        if x >= 'a' && x <= 'z' { continue; }
        if x >= 'A' && x <= 'Z' { continue; }
        if i == 0 || (x != '_' && x != '-' && (x < '0' || x > '9')) { return false; }
    }
    return true;
}

fn fill_random(data: u8[:]) -> bool {
    var at = 0;
    while at < data.len {
        let size = if data.len-at < 16 { data.len-at } else { 16 };
        if sh_call(318,sh_ptr(data[at]),size,0,0) != size { return false; }
        at += size;
    }
    return true;
}

// Fixed-size record. Never create, truncate or follow a final symlink.
// A single AD03 write publishes the whole new ciphertext and authenticator.
fn account_io(record: u8[:], write: bool) -> bool {
    let path = "/.avis-account\0";
    let op = if write { 1 } else { 0 };
    let fd = sh_call(257,-100,sh_ptr(path[0]),0x20000 | op,0);
    if fd < 0 { return false; }
    var st: u8[144] = [0;144];
    let ok = sh_call(5,fd,sh_ptr(st[0]),0,0) == 0 && le(st,24,4) == 0x8180 &&
        le(st,28,4) == 1000 && le(st,48,8) == 896 && record.len == 896 &&
        sh_call(op,fd,sh_ptr(record[0]),record.len,0) == record.len;
    return sh_call(3,fd,0,0,0) == 0 && ok;
}

fn save_account(record: u8[:], profiles: const u8[:], key: const u8[:]) -> bool {
    var next: u8[896] = [0;896];
    for i in 56 { next[i] = record[i]; }
    if !fill_random(next[56..80]) { return false; }
    seal_profiles(next[0],profiles[0],key[0]);
    if !account_io(next,true) { return false; }
    for j in next.len { record[j] = next[j]; }
    return true;
}

fn enroll(record: u8[:]) -> bool {
    print_bytes("Ilk kurulum | Tek yerel hesap\n");
    print_bytes("Ad: 1-32 karakter, harfle baslayin. Parola: 15-255 ASCII karakter.\n");
    var name: u8[33] = [0;33];
    var password: u8[256] = [0;256];
    var again: u8[256] = [0;256];
    var key: u8[32] = [0;32];
    var profiles: u8[800] = [0;800];
    loop {
        let n = ask("Yeni kullanici: ",name,false);
        if n == -1 || n == -5 { return false; }
        if n <= 0 || !valid_name(name[0..n]) {
            print_bytes("Ad gecersiz. Harf, rakam, - ve _ kullanin.\n");
            continue;
        }
        let a = ask("Yeni parola: ",password,true);
        var b = -1;
        if a >= 15 { b = ask("Parola tekrar: ",again,true); }
        let confirmed = a >= 15 && a == b && same(password[0..a],again[0..b]);
        wipe(again);
        if !confirmed {
            wipe(password);
            if a == -1 || a == -5 || (a >= 15 && (b == -1 || b == -5)) { return false; }
            print_bytes("Parola kisa, gecersiz veya eslesmedi. Yeniden deneyin.\n");
            continue;
        }
        wipe(record);
        let tag = "AVUSR01";
        for j in tag.len { record[j] = tag[j]; }
        record[7] = n as u8;
        for i in n { record[8+i] = name[i]; }
        let ok = fill_random(record[40..56]) && login_kdf(key[0],password[0],a,record[40]) == 0;
        wipe(password);
        // Replace the unclaimed marker in both alternating AD03 banks.
        // A single corrupt bank must not re-open first-time enrolment.
        let saved = ok && save_account(record,profiles,key) && account_io(record,true);
        wipe(key);
        return saved;
    }
}

fn auth_delay() {
    var ts: u8[16] = [0;16];
    ts[0] = 1;
    sh_call(35,sh_ptr(ts[0]),0,0,0);
}

// The caller clears both outputs before resuming any command or fork.
fn unlock(record: const u8[:], key: u8[:], profiles: u8[:]) -> i64 {
    var password: u8[256] = [0;256];
    let n = ask("Password: ",password,true);
    var rc = -13;
    if n == -1 || n == -5 { rc = n; }
    if n > 0 {
        let status = login_kdf(key[0],password[0],n,record[40]);
        if status != 0 { rc = -5; }
        else if open_profiles(record[0],profiles[0],key[0]) == 0 { rc = 0; }
    }
    wipe(password);
    return rc;
}

fn sign_in(record: const u8[:]) -> bool {
    var name: u8[33] = [0;33];
    var key: u8[32] = [0;32];
    var profiles: u8[800] = [0;800];
    let end = 8+(record[7] as i64);
    if !same(record[0..7],"AVUSR01") || end < 9 || end > 40 || !valid_name(record[8..end]) {
        return false;
    }
    loop {
        let n = ask("Login: ",name,false);
        if n == -1 || n == -5 { return false; }
        if n == -4 { continue; }
        let result = unlock(record,key,profiles);
        wipe(key);
        wipe(profiles);
        if result == -1 || result == -5 { return false; }
        if result == 0 && n > 0 && same(name[0..n],record[8..end]) { return true; }
        print_bytes("Giris basarisiz.\n");
        auth_delay();
    }
}

// Protect the account from accidental shell operations even with ./ and
// repeated / components. Executed children have no disk write capability.
fn reserved_path(line: const u8[:], start: i64) -> bool {
    var k = start;
    while k < line.len {
        if line[k] == 32 || line[k] == 47 { k += 1; continue; }
        let at = k;
        while k < line.len && line[k] != 32 && line[k] != 47 { k += 1; }
        if same(line[at..k],".avis-account") { return true; }
    }
    return false;
}

fn session(record: u8[:]) -> i64 {
    print_bytes("Avis | help  whoami  wifi  tty  curl  net  /program  logout: kilitle  exit\n");
    var line: u8[256] = [0;256];
    loop {
        let n = ask("avis> ",line,false);
        if n == -1 { return 0; }
        if n == -4 { continue; }
        if n < 0 {
            error(n);
            if n != -90 && n != -84 { return 1; }
            continue;
        }
        let begin = word(line[0..n],0);
        let end = stop_word(line[0..n],begin);
        if same(line[begin..end],"logout") && word(line[0..n],end) == n {
            wipe(line);
            sh_call(0x415d,0,0,0,0);
            return 2;
        }
        if same(line[begin..end],"whoami") && word(line[0..n],end) == n {
            print_bytes(record[8..8+record[7]]);
            print_bytes("\n");
            continue;
        }
        if same(line[begin..end],"wifi") {
            wifi_command(record,line[word(line[0..n],end)..n]);
            continue;
        }
        if same(line[begin..end],"help") && same(line[word(line[0..n],end)..n],"wifi") {
            wifi_usage();
            continue;
        }
        line[n] = 0;
        let cmd = line[begin..end];
        let paths = same(cmd,"mv") || same(cmd,"chmod");
        let first = word(line[0..n],end);
        let limit = if paths { n } else { stop_word(line[0..n],first) };
        if !same(cmd,"echo") && reserved_path(line[0..limit],first) { error(-13); continue; }
        if same(cmd,"tty") {
            if first == n { print_bytes("tty /program [arg]   Satir girisi. Seri hatta Ctrl+D ile bitir.\n"); }
            else { error(launch_file(line[0..n],first,false,true,false)); }
            continue;
        }
        if begin < n && line[begin] == '/' {
            let child = run_file(line[0..n],begin,false);
            error(child);
            continue;
        }
        line[n] = 10;
        let rc = process_line(line,n+1);
        if rc == 1 { return 0; }
        error(rc);
    }
}

export fn login_shell() -> i64 {
    var record: u8[896] = [0;896];
    if sh_call(102,0,0,0,0) != 1000 || !account_io(record,false) {
        print_bytes("Hesap okunamadi. Oturum acilmadi.\n");
        return 1;
    }
    if same(record[0..7],"AVSET01") {
        for j in 889 { if record[7+j] != 0 { return 1; } }
        if !enroll(record) { print_bytes("Kurulum tamamlanamadi.\n"); return 1; }
    }
    loop {
        print_bytes("Avis | tty1\n");
        if !sign_in(record) { print_bytes("Oturum acilmadi.\n"); return 1; }
        let rc = session(record);
        if rc != 2 { return rc; }
        print_bytes("Oturum kilitlendi.\n");
    }
}
