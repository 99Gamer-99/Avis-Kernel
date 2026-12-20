// Verify the 80x25 page captured from B8000 independently of serial output.
import std;
import os;

fn row_matches(screen: const u8[:], row: i64, text: const u8[:]) -> bool {
    // A full 80 columns would advance the VGA cursor before the newline.
    if screen.len != 4000 || row < 0 || row >= 25 || text.len >= 80 { return false; }
    for col in 80 {
        let at = 160*row+2*col;
        let ch = if col < text.len { text[col] } else { ' ' };
        if ch < 32 || ch > 126 || screen[at] != ch || screen[at+1] != 7 { return false; }
    }
    return true;
}

fn main() {
    let a = args();
    var serial: u8[>..] = [];
    var screen: u8[>..] = [];
    assert(a.len == 3 && read_file(a[1],serial) && read_file(a[2],screen));
    let names = words("help id uname uptime mem audit pwd ls cat echo mkdir write append mv rm rmdir chmod demo run win exit");
    let replies = split(serial,"\navis> ");
    assert(replies.len == 45);
    let rows = split(replies[1],'\n');
    assert(rows.len == names.len+1 && rows[0] == "help");
    assert(row_matches(screen,0,"  demo /tmp/selam"));
    assert(row_matches(screen,1,"  run /tmp/selam 42"));
    assert(row_matches(screen,2,"avis> help"));
    var width = 0;
    for i in names.len {
        let text = rows[1+i];
        assert(text.len > 21 && text[20] == 32 && text[21] != 32);
        assert(words(text)[0] == names[i]);
        assert(row_matches(screen,i+3,text));
        assert(replies[i+2] == str("help ",names[i],"\n",text));
        if text.len > width { width = text.len; }
    }
    assert(row_matches(screen,24,"avis> "));
    // The comparison must detect a broken attribute, glyph and wrap.
    screen[481] ^= 1;
    assert(!row_matches(screen,3,rows[1]));
    screen[481] ^= 1;
    screen[480] ^= 1;
    assert(!row_matches(screen,3,rows[1]));
    screen[480] ^= 1;
    assert(row_matches(screen,3,rows[1]));
    var full: u8[80] = [32;80];
    for i in 80 { full[i] = screen[480+2*i]; }
    assert(row_matches(screen,3,full[0..79]));
    assert(!row_matches(screen,3,full));

    let invalid = "Hata 22 kullanim icin help\n";
    assert(replies[23] == str("help rm extra\n",invalid,rows[1]));
    assert(replies[24] == str("help wr\n",invalid,rows[1]));
    assert(replies[25] == str("qwerty\n",invalid,"Bilinmeyen komut. Liste icin help yazin."));
    assert(replies[26] == str("write /tmp/a\n",invalid,rows[12]));
    assert(replies[27] == "cat /tmp/a\nHata 2 dosya bulunamadi");
    assert(replies[28] == "write /tmp/a ilk");
    assert(replies[29] == "write /tmp/a degisti\nHata 17 zaten var\nYeni bir ad secin veya eklemek icin append kullanin.");
    assert(replies[30] == "mv /tmp/a /tmp/b  ");
    assert(replies[31] == "chmod 600 /tmp/b  ");
    assert(replies[32] == "cat /tmp/b\nilk");
    assert(replies[33] == "mkdir /tmp/1234567890123456789012345678901234567890123456789\nHata 36 dosya adi veya yol cok uzun");
    assert(replies[34] == str("run /tmp/b 1 2 3 4 5 6 7 8 9 0 a b c d e f\nHata 7 cok fazla arguman\n",rows[19]));
    assert(replies[35] == "echo son\nson");
    assert(replies[36] == "mkdir /tmp/d" && replies[37] == "mkdir /tmp/d/alt");
    assert(replies[38] == "write /tmp/d/alt/not veri");
    assert(replies[39] == str("mv /tmp/d /tmp/d/alt/yeni\n",invalid,rows[14]));
    assert(replies[40] == "cat /tmp/b\nilk" && replies[41] == "cat /tmp/d/alt/not\nveri");
    assert(replies[42] == "mv /tmp/d /tmp/d2" && replies[43] == "cat /tmp/d2/alt/not\nveri");
    print("Console text OK, VGA 4000 bytes, 21 topics, max width ",width,", error recovery OK");
}
