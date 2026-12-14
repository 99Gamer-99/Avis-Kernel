extern fn serial_init();
extern fn serial_write(byte: u8);
extern fn serial_write_str(ptr: const u8&, len: i64);

fn serial_text(text: const u8[:]) {
    if text.len > 0 { serial_write_str(text[0], text.len); }
}
