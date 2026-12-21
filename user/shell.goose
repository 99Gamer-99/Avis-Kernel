// Ring 3 text console. All file and process operations go through the ABI.
extern fn sh_call(n: i64, a: i64, b: i64, c: i64, d: i64) -> i64;
extern fn sh_ptr(src: const u8&) -> i64;
extern fn sh_sample() -> i64;
extern fn sh_size() -> i64;

fn print_bytes(s: const u8[:]) {
    if s.len != 0 { sh_call(1,1,sh_ptr(s[0]),s.len,0); }
}

fn num(n: i64) {
    var digit: u8[1] = [0];
    var place = 1;
    while n/place >= 10 { place *= 10; }
    while place > 0 {
        digit[0] = (48+n/place%10) as u8;
        print_bytes(digit);
        place /= 10;
    }
}

fn error(rc: i64) {
    if rc >= 0 { return; }
    print_bytes("Hata ");
    num(-rc);
    if rc == -2 { print_bytes(" dosya bulunamadi"); }
    if rc == -5 { print_bytes(" okuma veya yazma hatasi"); }
    if rc == -7 { print_bytes(" cok fazla arguman"); }
    if rc == -8 { print_bytes(" calistirilabilir dosya degil"); }
    if rc == -9 { print_bytes(" gecersiz dosya taniticisi"); }
    if rc == -11 { print_bytes(" kaynak su an kullanilamiyor"); }
    if rc == -12 { print_bytes(" bellek yetersiz"); }
    if rc == -16 { print_bytes(" dosya kullanimda"); }
    if rc == -24 { print_bytes(" acik dosya sinirina ulasildi"); }
    if rc == -27 { print_bytes(" dosya boyutu siniri asildi"); }
    if rc == -28 { print_bytes(" yer kalmadi"); }
    if rc == -17 { print_bytes(" zaten var"); }
    if rc == -1 || rc == -13 { print_bytes(" izin yok"); }
    if rc == -20 { print_bytes(" dizin degil"); }
    if rc == -21 { print_bytes(" dosya degil"); }
    if rc == -22 { print_bytes(" kullanim icin help"); }
    if rc == -30 { print_bytes(" salt okunur"); }
    if rc == -36 { print_bytes(" dosya adi veya yol cok uzun"); }
    if rc == -39 { print_bytes(" dizin dolu"); }
    if rc == -40 { print_bytes(" baglanti izlenemedi"); }
    if rc == -84 { print_bytes(" desteklenmeyen karakter, komut iptal edildi"); }
    if rc == -90 { print_bytes(" satir fazla uzun"); }
    print_bytes("\n");
    if rc == -90 { print_bytes("Komut iptal edildi. En fazla 255 karakter girin.\n"); }
    if rc == -84 { print_bytes("Yalnizca yazdirilabilir ASCII karakterleri kullanin.\n"); }
}

fn same(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for j in a.len { if a[j] != b[j] { return false; } }
    return true;
}

fn word(data: const u8[:], at: i64) -> i64 {
    var n = at;
    while n < data.len && data[n] == 32 { n += 1; }
    return n;
}

fn stop_word(data: const u8[:], at: i64) -> i64 {
    var n = at;
    while n < data.len && data[n] != 32 { n += 1; }
    return n;
}

// A single source for the 80x25 overview, help NAME and syntax errors.
// Only show known text. Never copy a malformed command into diagnostics.
fn usage(topic: const u8[:]) -> bool {
    if same(topic,"curl") {
        print_bytes("curl URL             Giris diskinde HTTP veya HTTPS. Ornek: curl https://example.com/\n");
        return true;
    }
    if same(topic,"net") {
        print_bytes("net /program [ARG]   Diskteki programa ag izni ver. Yalniz guvendigin kodu calistir.\n");
        return true;
    }
    let rows = """
        help [KOMUT]         Tum komutlari listele. Tek komut icin help chmod yaz
        id                   Kullanici, grup ve surec numaralarini goster
        uname                Sistem adini, surumu ve mimariyi goster
        uptime               Acilistan beri gecen saniyeyi goster
        mem                  Bu surecin sayfa kullanimini ve sinirini goster
        audit                Ret sayisini ve son 16 kaydi goster. En yeni kayit ustte
        pwd                  Calisma dizinini goster. Kok dizin sabittir (/)
        ls [YOL]             Listele. d dizin, - dosya, l baglanti
        cat YOL              Dosya icerigini goster (en fazla 16 KiB)
        echo [METIN]         Metni ekrana yaz
        mkdir YOL            Yeni dizin olustur
        write YOL METIN      Yeni dosyaya bir satir yaz. Varsa uzerine yazmaz
        append YOL METIN     Var olan dosyanin sonuna bir satir ekle
        mv ESKI YENI         Dizin kendi altina tasinamaz. Hedef dosya degisebilir
        rm YOL               Dosyayi sil
        rmdir YOL            Bos dizini sil
        chmod MOD YOL        Izinleri uc basamakla ayarla (0-7). 600 veya 700 gibi
        demo YOL             Yeni bir dosyada ornek ELF programi olustur
        run YOL [ARG...]     ELF programi calistir. Yol dahil en fazla 16 sozcuk
        win YOL              PE32+ konsol ornegini argumansiz calistir
        exit                 Oturumu kapat

        """;
    if topic.len == 0 {
        print_bytes(rows);
        return true;
    }
    var start = 0;
    for i in rows.len {
        if rows[i] == 10 {
            let row = rows[start..i+1];
            if same(topic,row[0..stop_word(row,0)]) {
                print_bytes(row);
                return true;
            }
            start = i+1;
        }
    }
    return false;
}

fn le(buf: const u8[:], at: i64, len: i64) -> i64 {
    var n = 0;
    for j in len { n = n*256+buf[at+len-1-j]; }
    return n;
}

fn show_file(fd: i64, listing: bool) -> i64 {
    var buf: u8[512] = [0;512];
    let op = if listing { 217 } else { 0 };
    var unfinished = false;
    for chunk in 32 {
        let n = sh_call(op,fd,sh_ptr(buf[0]),buf.len,0);
        if n <= 0 {
            if unfinished { print_bytes("\n"); }
            return n;
        }
        if n > buf.len { return -5; }
        unfinished = !listing && buf[n-1] != 10;
        var pos = 0;
        while pos < n {
            var start = pos;
            var end = n;
            if listing {
                if n-pos < 24 { return -5; }
                end = pos+le(buf,pos+16,2);
                if end <= pos+19 || end > n { return -5; }
                if buf[pos+18] == 4 { print_bytes("d "); }
                else if buf[pos+18] == 10 { print_bytes("l "); }
                else { print_bytes("- "); }
                start += 19;
            }
            var last = start;
            while last < end && (!listing || buf[last] != 0) {
                let ch = buf[last];
                if (ch < 32 && (listing || ch != 10)) || ch > 126 { buf[last] = '?'; }
                last += 1;
            }
            sh_call(1,1,sh_ptr(buf[start]),last-start,0);
            if listing { print_bytes("\n"); }
            pos = end;
        }
    }
    let extra = sh_call(op,fd,sh_ptr(buf[0]),buf.len,0);
    if unfinished { print_bytes("\n"); }
    if extra > 0 { print_bytes("[16 KiB gosterildi]\n"); return 0; }
    return extra;
}

fn run_file(line: u8[:], start: i64, windows: bool) -> i64 {
    return launch_file(line,start,windows,false,!windows && same(line[start..stop_word(line,start)],"/curl"));
}

fn launch_file(line: u8[:], start: i64, windows: bool, interactive: bool, network: bool) -> i64 {
    let command_end = stop_word(line,start);
    var args: u8[136] = [0;136];
    var pos = start;
    var count = 0;
    while pos < line.len {
        if count == 16 { return -7; }
        let ptr = sh_ptr(line[pos]);
        for j in 8 { args[count*8+j] = ((ptr >> (8*j)) & 255) as u8; }
        count += 1;
        let end = stop_word(line,pos);
        pos = word(line,end);
        if end < line.len { line[end] = 0; }
    }
    if windows && count != 1 { return -22; }
    let packaged = !interactive && !windows && same(line[start..command_end],"/paket") &&
                   sh_call(0x4158,0,0,0,0) == 13;
    let pid = sh_call(57,0,0,0,0);
    if pid < 0 { return pid; }
    if pid == 0 {
        // Only the explicit TTY mode requests stdin. No disk mutations.
        let rights = if network { 24 } else if interactive && !windows { 9 } else if packaged { 12 } else { 8 };
        // Leave CPU time for wait and a new prompt even if the program spins.
        let ticks = sh_call(0x4156,2,0,0,0);
        if (ticks <= 75 || sh_call(0x4156,0,0,75,0) == 0) && sh_call(0x4158,1,rights,0,0) == 0 {
            if windows { error(sh_call(0x415b,sh_ptr(line[start]),0,0,0)); }
            else { error(sh_call(59,sh_ptr(line[start]),sh_ptr(args[0]),0,0)); }
        }
        sh_call(60,126,0,0,0);
        return -5;
    }
    var st: u8[4] = [0;4];
    let rc = sh_call(61,pid,sh_ptr(st[0]),0,0);
    if rc < 0 { return rc; }
    // Programs may omit LF. The status belongs to the shell, on its own line.
    print_bytes("\n");
    if st[0] != 0 { print_bytes("Sinyal "); num(st[0]); }
    else { print_bytes("Cikis "); num(st[1]); }
    print_bytes("\n");
    return 0;
}

fn dispatch(line: u8[:], begin: i64, end: i64, start: i64) -> i64 {
    let cmd = line[begin..end];
    if same(cmd,"echo") { print_bytes(line[start..line.len]); print_bytes("\n"); return 0; }
    if same(cmd,"net") {
        if start == line.len { print_bytes("net /program [arg]   Ag erisimi ile calistir.\n"); return 0; }
        return launch_file(line,start,false,false,true);
    }
    if same(cmd,"curl") {
        var path: u8[258] = [0;258];
        path[0] = '/';
        for i in line.len-begin { path[i+1] = line[begin+i]; }
        return launch_file(path[0..1+line.len-begin],0,false,false,true);
    }
    let windows = same(cmd,"win");
    if same(cmd,"run") || windows {
        if start == line.len { return -22; }
        return run_file(line,start,windows);
    }
    if same(cmd,"help") {
        let last = stop_word(line,start);
        if word(line,last) != line.len || !usage(line[start..last]) { return -22; }
        return 0;
    }
    var buf: u8[390] = [0;390];
    if start == line.len {
        if same(cmd,"exit") { return 1; }
        if same(cmd,"audit") {
            let total = sh_call(0x415a,16,0,0,0);
            if total < 0 { return total; }
            print_bytes("Ret sayisi "); num(total); print_bytes("\n");
            for i in 16 {
                if i >= total { break; }
                let rec = sh_call(0x415a,i,0,0,0);
                if rec < 0 { return rec; }
                print_bytes("pid="); num(rec/16777216);
                print_bytes(" cagri="); num((rec/256)%65536);
                print_bytes(" hata="); num(rec%256); print_bytes("\n");
            }
            return 0;
        }
        if same(cmd,"id") {
            print_bytes("uid="); num(sh_call(102,0,0,0,0));
            print_bytes(" gid="); num(sh_call(104,0,0,0,0));
            print_bytes(" pid="); num(sh_call(39,0,0,0,0));
            print_bytes("\n");
            return 0;
        }
        if same(cmd,"uname") {
            let rc = sh_call(63,sh_ptr(buf[0]),0,0,0);
            if rc != 0 { return rc; }
            for i in 5 {
                var n = 0;
                while n < 65 && buf[i*65+n] != 0 { n += 1; }
                if i > 0 { print_bytes(" "); }
                sh_call(1,1,sh_ptr(buf[i*65]),n,0);
            }
            print_bytes("\n");
            return 0;
        }
        if same(cmd,"uptime") {
            let rc = sh_call(228,1,sh_ptr(buf[0]),0,0);
            if rc != 0 { return rc; }
            num(le(buf,0,8)); print_bytes(" saniye\n");
            return 0;
        }
        if same(cmd,"pwd") {
            let rc = sh_call(79,sh_ptr(buf[0]),buf.len,0,0);
            if rc <= 0 { return rc; }
            sh_call(1,1,sh_ptr(buf[0]),rc-1,0);
            print_bytes("\n");
            return 0;
        }
        if same(cmd,"mem") {
            print_bytes("Surec sayfalari "); num(sh_call(0x4156,3,0,0,0));
            print_bytes("/"); num(sh_call(0x4156,1,0,0,0));
            print_bytes(" x 4 KiB\n");
            return 0;
        }
        if !same(cmd,"ls") { return -22; }
    }
    let last = stop_word(line,start);
    let rest = word(line,last);
    if same(cmd,"chmod") || same(cmd,"mv") {
        let tail = stop_word(line,rest);
        if rest >= line.len || word(line,tail) != line.len { return -22; }
        if tail < line.len { line[tail] = 0; }
        line[last] = 0;
        let target = sh_ptr(line[rest]);
        if same(cmd,"mv") { return sh_call(264,-100,sh_ptr(line[start]),-100,target); }
        if last-start != 3 { return -22; }
        var mode = 0;
        for i in 3 {
            let digit = line[start+i];
            if digit < 48 || digit > 55 { return -22; }
            mode = mode*8+digit-48;
        }
        return sh_call(90,target,mode,0,0);
    }
    let create = same(cmd,"write");
    let save = create || same(cmd,"append");
    if save != (rest < line.len) { return -22; }
    buf[0] = '/';
    var path = sh_ptr(buf[0]);
    if start < line.len {
        if last < line.len { line[last] = 0; }
        path = sh_ptr(line[start]);
    }
    if same(cmd,"mkdir") { return sh_call(258,-100,path,448,0); }
    if same(cmd,"rm") { return sh_call(263,-100,path,0,0); }
    if same(cmd,"rmdir") { return sh_call(263,-100,path,512,0); }
    if same(cmd,"demo") {
        // O_EXCL and mode 0600. Publish execute permission only after close.
        let dest = sh_call(257,-100,path,193 | 0x20000,384);
        if dest < 0 { return dest; }
        let size = sh_size();
        let n = sh_call(1,dest,sh_sample(),size,0);
        let rc = sh_call(3,dest,0,0,0);
        if n < 0 { return n; }
        if n != size || rc != 0 { return -5; }
        return sh_call(90,path,448,0,0);
    }
    let listing = same(cmd,"ls");
    if !listing && !same(cmd,"cat") && !save { return -22; }
    var flags = if listing { 65536 } else { 0 };
    if save { flags = if create { 193 } else { 1025 }; }
    let fd = sh_call(257,-100,path,flags | 0x20000,384);
    if fd < 0 { return fd; }
    var result = 0;
    if save {
        let n = line.len-rest;
        for i in n { buf[i] = line[rest+i]; }
        buf[n] = 10;
        result = sh_call(1,fd,sh_ptr(buf[0]),n+1,0);
        if result == n+1 { result = 0; }
        else if result >= 0 { result = -5; }
    } else { result = show_file(fd,listing); }
    let closed = sh_call(3,fd,0,0,0);
    return if result < 0 { result } else { closed };
}

fn process_line(data: u8[:], n: i64) -> i64 {
    if n <= 0 || n > data.len || data[n-1] != 10 { return -5; }
    data[n-1] = 0;
    let line = data[0..n-1];
    let start = word(line,0);
    if start == line.len { return 0; }
    let end = stop_word(line,start);
    let rc = dispatch(line,start,end,word(line,end));
    if rc == -22 || rc == -7 {
        error(rc);
        if !usage(line[start..end]) { print_bytes("Bilinmeyen komut. Liste icin help yazin.\n"); }
        return 0;
    }
    if rc == -17 && same(line[start..end],"write") {
        error(rc);
        print_bytes("Yeni bir ad secin veya eklemek icin append kullanin.\n");
        return 0;
    }
    return rc;
}

export fn shell(cd: i64) -> i64 {
    print_bytes("Avis | Metin konsolu | help\n");
    if cd == 1 || sh_call(0x4158,0,0,0,0) == 3 {
        print_bytes("RAM oturumu. Dosyalar cikista silinir.\n");
    }
    if cd == 1 {
        print_bytes("Ornek program icin bu iki komutu sirayla girin.\n");
        print_bytes("  demo /tmp/selam\n  run /tmp/selam 42\n");
    }
    var line: u8[256] = [0;256];
    loop {
        print_bytes("avis> ");
        let n = sh_call(0,0,sh_ptr(line[0]),line.len,0);
        if n == 0 { return 0; }
        if n == -4 { continue; }
        if n < 0 {
            error(n);
            if n != -90 && n != -84 { return 1; }
            continue;
        }
        let rc = process_line(line,n);
        if rc == 1 { return 0; }
        error(rc);
    }
}
