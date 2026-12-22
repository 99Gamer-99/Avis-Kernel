import squash;
import elfstream;
extern fn ZSTD_decompress(out: u8&, cap: i64, src: const u8&, size: i64) -> i64;
extern fn uncompress2(out: u8&, cap: i64&, src: const u8&, size: i64&) -> i32;
extern fn lzma_stream_buffer_decode(limit: u64&, flags: u32, allocator: i64,
    src: const u8&, consumed: i64&, size: i64, out: u8&, produced: i64&, cap: i64) -> i32;

var block_size: i64;
var codec: i64;
fn decode(out: u8[:], src: const u8[:]) -> i64 {
    var capacity = out.len;
    var size = src.len;
    if size == 0 || capacity == 0 { return -1; }
    if codec == 6 {
        let used = ZSTD_decompress(out[0],capacity,src[0],size);
        if used > 0 && used <= capacity { return used; }
    } else if codec == 1 {
        if uncompress2(out[0],capacity,src[0],size) == 0 && size == src.len { return capacity; }
    } else if codec == 4 {
        var limit = 8388608 as u64;
        var consumed = 0;
        var produced = 0;
        if lzma_stream_buffer_decode(limit,0,0,src[0],consumed,size,out[0],produced,capacity) == 0 &&
           consumed == size { return produced; }
    }
    return -1;
}
extern fn pk_shell(script: const u8&, argv: i64) -> i64;
fn interpreter(head: const u8[:], line: const u8[:]) -> bool {
    if head.len < line.len { return false; }
    for i in line.len { if head[i] != line[i] { return false; } }
    return true;
}
var first: i64;
var shell: bool;
export fn workspace(tmp: u8[:], old: u8[:]) -> i64 {
    let begin = DATA_START+block_size;
    if old.len == 0 {
        if !build_index(tmp) {
            if quota { say("SquashFS index quota\n"); return 7; }
            say("Invalid SquashFS tree\n");
            return 65;
        }
        if !validate_links(tmp) || !open_member(tmp,"AppRun",true) || file_bytes == 0 {
            say("AppRun missing or unsupported\n");
            return 65;
        }
        first = next_block(tmp,0);
        if first <= 0 { say("AppRun data error\n"); return 66; }
        let head = tmp[begin..begin+first];
        say("AppRun bytes "); number(file_bytes); say("\n");
        if first >= 2 && le(head,0,2) == 0x2123 {
            if !interpreter(head,"#!/bin/bash\n") && !interpreter(head,"#!/usr/bin/bash\n") &&
               !interpreter(head,"#!/usr/bin/env bash\n") && !interpreter(head,"#!/bin/sh\n") {
                say("Unsupported interpreter\n");
                return 126;
            }
            // Exec arguments have a separate per-process budget. Include
            // the terminator in the mapping even on a page boundary.
            if file_bytes >= 6144 { return 7; }
            shell = true;
            return -(file_bytes+1);
        }
        let n = needed(head,file_bytes);
        if n < 0 || n > IMAGE { return 8; }
        return -n;
    }
    var at = 0;
    var count = first;
    let size = if shell { file_bytes } else { tmp.len };
    while at < size {
        if at != 0 { count = next_block(old,at); }
        if count <= 0 { return 66; }
        if count > size-at { count = size-at; }
        for i in count { tmp[at+i] = old[begin+i]; }
        at += count;
    }
    if shell {
        var sum = 0;
        for i in size {
            if tmp[i] == 0 { return 126; }
            sum += tmp[i];
        }
        tmp[size] = 0;
        say("AppRun script sum "); number(sum); say(" Bash\n");
        let err = pk_shell(tmp[0],vector);
        // The script, invocation and environment share the exec budget.
        if err == -7 { say("AppRun argument quota\n"); return 7; }
        say("Bash exec errno "); number(-err); say("\n");
        return 126;
    }
    return launch(tmp,vector);
}
export fn package(args: i64) -> i64 {
    let error = open_input(args);
    if error != 0 { return error; }
    var head: u8[64] = [0;64];
    if !read_at(0,head) { return 5; }
    if le(head,8,3) != 0x024941 || !superblock(head) { say("AppImage header error\n"); return 64; }
    say("SquashFS offset "); number(base); say(" block "); number(block_size);
    say(" codec "); number(codec); say(" inodes "); number(records); say("\n");
    // Two decoded pages, one compressed page, two data blocks, and
    // 256 bytes per non-root name plus 23 bytes per inode. The mapping
    // is smaller than 3 MiB + 116 KiB, independent
    // of the uncompressed size. No files are created on the guest disk.
    if records > INDEX_MAX { say("SquashFS index quota\n"); return 7; }
    name_start = DATA_START+2*block_size;
    row_start = name_start+(records-1)*256;
    seen_start = row_start+18*records;
    hash_start = seen_start+records;
    return -(hash_start+4*records);
}
