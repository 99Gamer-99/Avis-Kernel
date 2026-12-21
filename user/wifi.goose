// Offline WPA personal profiles, 8 fixed 100-byte slots. The radio is not
// emulated here. A saved passphrase is never evidence of association.
extern fn qrcodegen_encodeBinary(tmp: u8&, n: i64, output: u8&, level: i32,
    lo: i32, hi: i32, mask: i32, boost: bool) -> bool;

fn wifi_usage() {
    print_bytes("Wi-Fi | Radyo surucusu yok. Baglanti ve erisim noktasi kapali.\n");
    print_bytes("wifi add          WPA/WPA2 agi kaydet veya ayni adi guncelle\n");
    print_bytes("wifi list         Kayitli aglari listele\n");
    print_bytes("wifi show N       Parolayi VGA ekraninda goster\n");
    print_bytes("wifi qr N         VGA ekraninda QR kodu goster\n");
    print_bytes("wifi forget N     N numarali kaydi sil\n");
    print_bytes("Seri terminal icin show veya qr sonuna tty ekleyin. Kayit riski var.\n");
}

fn qr_field(data: u8[:], pos: i64, value: const u8[:]) -> i64 {
    var at = pos;
    for i in value.len {
        let ch = value[i];
        if ch == 92 || ch == 59 || ch == 44 || ch == 34 || ch == 58 {
            data[at] = 92;
            at += 1;
        }
        data[at] = ch;
        at += 1;
    }
    return at;
}

fn share_profile(ssid: const u8[:], pass: const u8[:], qr: bool, tty: i64) -> i64 {
    print_bytes("Gizlemek icin Enter. 15 saniye sonra kapanir.\n");
    if !qr { return sh_call(0x415d,1,sh_ptr(pass[0]),pass.len,tty); }
    // Version 9 holds 230 bytes. At most 208 after escaping 32+63 bytes.
    var tmp: u8[353] = [0;353];
    var bits: u8[353] = [0;353];
    let prefix = "WIFI:T:WPA;S:";
    for i in prefix.len { tmp[i] = prefix[i]; }
    let at = qr_field(tmp,prefix.len,ssid);
    tmp[at] = ';'; tmp[at+1] = 'P'; tmp[at+2] = ':';
    let end = qr_field(tmp,at+3,pass);
    tmp[end] = ';'; tmp[end+1] = ';';
    let ok = qrcodegen_encodeBinary(tmp[0],end+2,bits[0],0,1,9,-1,true);
    wipe(tmp);
    var result = -22;
    if ok {
        let size = bits[0] as i64;
        result = sh_call(0x415d,2,sh_ptr(bits[0]),1+(size*size+7)/8,tty);
    }
    wipe(bits);
    return result;
}

fn add_wifi(profiles: u8[:]) -> bool {
    var name: u8[33] = [0;33];
    let n = ask("Ag adi: ",name,false);
    if n < 1 { print_bytes("Ag adi 1-32 ASCII karakter olmali.\n"); return false; }
    var index = -1;
    for i in 8 {
        let at = i*100;
        let len = profiles[at] as i64;
        if len == 0 && index < 0 { index = i; }
        if len == n && same(profiles[at+2..at+2+n],name[0..n]) { index = i; break; }
    }
    if index < 0 { print_bytes("Sekiz kayit dolu. Once wifi forget N kullanin.\n"); return false; }
    var password: u8[64] = [0;64];
    let plen = ask("Ag parolasi: ",password,true);
    if plen < 8 {
        wipe(password);
        print_bytes("WPA parolasi 8-63 ASCII karakter olmali.\n");
        return false;
    }
    let at = index*100;
    wipe(profiles[at..at+100]);
    profiles[at] = n as u8;
    profiles[at+1] = plen as u8;
    for i in n { profiles[at+2+i] = name[i]; }
    for i in plen { profiles[at+34+i] = password[i]; }
    wipe(password);
    return true;
}

fn wifi_action(record: u8[:], profiles: u8[:], key: const u8[:], cmd: const u8[:], index: i64, tty: i64) {
    if same(cmd,"list") {
        var count = 0;
        for i in 8 {
            let at = i*100;
            let n = profiles[at] as i64;
            if n > 0 && n <= 32 {
                num(i+1); print_bytes("  "); print_bytes(profiles[at+2..at+2+n]);
                print_bytes("  [gizli]\n");
                count += 1;
            }
        }
        if count == 0 { print_bytes("Kayitli ag yok.\n"); }
        return;
    }
    if same(cmd,"add") {
        if !add_wifi(profiles) { return; }
    } else {
        let at = index*100;
        let n = profiles[at] as i64;
        let plen = profiles[at+1] as i64;
        if n == 0 || n > 32 || plen < 8 || plen > 63 { print_bytes("Kayit bulunamadi.\n"); return; }
        if !same(cmd,"forget") {
            let rc = share_profile(profiles[at+2..at+2+n],profiles[at+34..at+34+plen],same(cmd,"qr"),tty);
            if rc == 0 { print_bytes("Gizlendi.\n"); }
            else { print_bytes("Gosterim acilamadi.\n"); }
            return;
        }
        wipe(profiles[at..at+100]);
    }
    if !save_account(record,profiles,key) { print_bytes("Kayit yazilamadi.\n"); }
    else if same(cmd,"forget") { print_bytes("Kayit silindi.\n"); }
    else { print_bytes("Ag kaydedildi. Baglanti kurulmadi.\n"); }
}

fn wifi_command(record: u8[:], args: const u8[:]) {
    let end = stop_word(args,0);
    let cmd = args[0..end];
    let start = word(args,end);
    let display = same(cmd,"show") || same(cmd,"qr");
    var index = -1;
    var serial = 0;
    if display || same(cmd,"forget") {
        let last = stop_word(args,start);
        if last != start+1 || args[start] < '1' || args[start] > '8' { wifi_usage(); return; }
        index = (args[start] as i64)-49;
        let tail = word(args,last);
        if tail < args.len {
            if !display || !same(args[tail..args.len],"tty") { wifi_usage(); return; }
            print_bytes("Uyari: Seri hat kaydi parolayi veya QR kodunu saklayabilir.\n");
            serial = 1;
        }
    } else if (!same(cmd,"add") && !same(cmd,"list")) || start != args.len {
        wifi_usage();
        return;
    }
    var key: u8[32] = [0;32];
    var profiles: u8[800] = [0;800];
    print_bytes("Hesabi dogrulayin.\n");
    if unlock(record,key,profiles) == 0 {
        wifi_action(record,profiles,key,cmd,index,serial);
    } else {
        print_bytes("Giris basarisiz.\n");
        auth_delay();
    }
    wipe(key);
    wipe(profiles);
}
