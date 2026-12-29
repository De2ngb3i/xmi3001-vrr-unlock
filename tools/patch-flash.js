#!/usr/bin/env node
// SPDX-License-Identifier: MIT
// No warranty. Modifies monitor firmware - use at your own risk. See LICENSE.
//
// patch-flash.js - builds the T7 VRR patch image (DPCD 0x00007 = 0xC0, MSA_TIMING_PAR_IGNORED)
// from the original Xiaomi A27Qi (2026) / XMI3001 SPI flash dump.
//
// The patch is firmware-version specific: the input dump is checked by SHA-256 and any other
// dump is refused. Supported original dump:
//   sha256 01727fa36b5161fdd43f5714b723b5b4f072e5e92348de065c106345080463f7  (2 MiB)
// Expected patched image:
//   sha256 7047ee764e092a6a1bafc6298e50d23e8ab0f4b98c9748c4ca15a4393389dcda
//
// usage: node patch-flash.js [origDump] [outPath]
//   origDump default: ./xmi3001-flash-dump1.bin   (current directory)
//   outPath  default: ./flash-t7-patched.bin      (current directory)
//
// What it patches (all inside the uncompressed crt0 block / container header at flash 0x30080+):
//   1. flash 0x30244 (runtime 0x2001C4, crt0 entry jump): redirect to our installer at 0x202200
//   2. flash 0x32280 (runtime 0x202200): installer code (writes 3 RAM patches, cache-syncs, jumps to main 0x276CAF)
//      RAM patches (main firmware is loaded decompressed at RAM 0x203800 by crt0/stage2):
//        - runtime 0x21F27F (file 0x1BA7F):  bg.jal 0x124C7 -> bg.jal 0x202260 (hook into port-init loop of handler 0x1B9E6)
//        - runtime 0x214A2F (file 0x1122F):  bn.beqi r4,1,0x11261 -> bn.j 0x11261 (force "set" path in 0x1120B port0)
//        - runtime 0x214A5E (file 0x1125E):  bn.bnei r4,1,0x11232 -> bn.j 0x11261 (force "set" path in 0x1120B port1/2)
//   3. flash 0x322E0 (runtime 0x202260): stub executed on every hook hit
//        bg.jal 0x215CC7 ; call original 0x124C7(port, 1)
//        bt.mov r3,r11 ; bt.movi r4,1 ; bg.jal 0x214A0B ; 0x1120B(port,1) -> set bit6 of regs port_base+0x1103 and +0x12E8
//        bt.mov r3,r11 ; bt.movi r4,7 ; bn.ori r5,r0,0xC0 ; bg.jal 0x216042 ; 0x12842(port,7,0xC0) -> DPCD 0x00007 = 0xC0
//        bg.j 0x21F283 ; return to the loop after the original call site
//   4. flash 0x10014: CRC32 of the container [0x30080, 0xD40BC) (poly 0x04C11DB7, init 0, no xorout, little-endian)
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const SRC_SHA256 = '01727fa36b5161fdd43f5714b723b5b4f072e5e92348de065c106345080463f7';
const OUT_SHA256 = '7047ee764e092a6a1bafc6298e50d23e8ab0f4b98c9748c4ca15a4393389dcda';
const IMG_SIZE = 0x200000;

const sha256 = (buf) => crypto.createHash('sha256').update(buf).digest('hex');

const origPath = process.argv[2] || path.join(process.cwd(), 'xmi3001-flash-dump1.bin');
const outPath = process.argv[3] || path.join(process.cwd(), 'flash-t7-patched.bin');
if (path.resolve(origPath) === path.resolve(outPath)) {
  console.error('ERROR: outPath must differ from origDump (refusing to overwrite the input)');
  process.exit(1);
}

if (!fs.existsSync(origPath)) {
  console.error('ERROR: dump file not found: ' + origPath);
  console.error('Read the monitor flash first (tools/read-flash.ps1) or pass the dump path explicitly.');
  process.exit(1);
}
const img = Buffer.from(fs.readFileSync(origPath));
if (img.length !== IMG_SIZE) {
  console.error('ERROR: expected a ' + IMG_SIZE + '-byte dump, got ' + img.length + ' bytes: ' + origPath);
  process.exit(1);
}
const inHash = sha256(img);
if (inHash !== SRC_SHA256) {
  console.error('ERROR: unsupported firmware dump.');
  console.error('  got      sha256 ' + inHash);
  console.error('  expected sha256 ' + SRC_SHA256);
  console.error('This patch only supports the exact dump listed above. Nothing was written.');
  process.exit(1);
}

// CRC-32, poly 0x04C11DB7, MSB-first, init 0, no reflect/xorout (matches firmware container check)
function crcMsb(buf) {
  let c = 0;
  for (let i = 0; i < buf.length; i++) {
    c ^= buf[i] << 24;
    for (let k = 0; k < 8; k++) c = (c & 0x80000000) ? (((c << 1) ^ 0x04C11DB7) >>> 0) : ((c << 1) >>> 0);
    c >>>= 0;
  }
  return c >>> 0;
}

// AEON R2 instruction encoders (big-endian)
// 32-bit: op 0x39 = jal/j; delta in bits 1..25 (unscaled, may be odd); bit0: 0 = jal (link r9), 1 = j
const bg = (pc, target, link) => {
  const d = (target - pc) | 0;
  const v = ((0x39 << 26) | ((d & 0x1ffffff) << 1) | (link ? 0 : 1)) >>> 0;
  const b = Buffer.alloc(4); b.writeUInt32BE(v); return b;
};
// 24-bit: op<<18 | rD<<13 | rA<<8 | imm8
const bn = (op, rD, rA, low8) => {
  const v = ((op << 18) | (rD << 13) | (rA << 8) | (low8 & 0xff)) >>> 0;
  return Buffer.from([(v >> 16) & 255, (v >> 8) & 255, v & 255]);
};
// bg.movhi rD, imm16 (op 0x30, imm in bits 5..20, bit0=1)
const mv = (rD, imm16) => {
  const v = ((0x30 << 26) | (rD << 21) | ((imm16 & 0xffff) << 5) | 1) >>> 0;
  const b = Buffer.alloc(4); b.writeUInt32BE(v); return b;
};
// bg.ori rD, rA, imm16 (op 0x32)
const ori = (rD, rA, imm16) => {
  const v = ((0x32 << 26) | (rD << 21) | (rA << 16) | (imm16 & 0xffff)) >>> 0;
  const b = Buffer.alloc(4); b.writeUInt32BE(v); return b;
};
// 16-bit bt: (op<<10) | (rD<<5) | A
const bt = (op, rD, A) => {
  const v = ((op << 10) | (rD << 5) | (A & 31)) >>> 0;
  return Buffer.from([(v >> 8) & 255, v & 255]);
};

// 1. crt0 jump: bg.j from runtime 0x2001C4 (flash 0x30244) -> installer 0x202200
bg(0x2001c4, 0x202200, false).copy(img, 0x30244);

// 2. installer at flash 0x32280 (runtime 0x202200)
let pc = 0x202200;
const parts = [];
const emit = b => { parts.push(b); pc += b.length; };
// write patches into RAM: bg.movhi r7,0x21 ; bg.ori r7,r7,addr&0xffff ; for each byte: bn.ori r8,r0,byte ; bn.sbz [r7+i],r8
function wr(addr, bytes) {
  emit(mv(7, 0x21)); emit(ori(7, 7, addr & 0xffff));
  bytes.forEach((by, i) => { emit(bn(0x14, 8, 0, by)); emit(bn(0x06, 8, 7, i)); });
}
wr(0xF27F, [0xE7, 0xFC, 0x5F, 0xC2]); // runtime 0x21F27F: bg.jal 0x21F283 -> bg.jal 0x202260 (hook)
wr(0x4A2F, [0x2C, 0x00, 0x32]);        // runtime 0x214A2F: bn.j 0x214A61 (always "set" branch in 0x1120B, port 0)
wr(0x4A5E, [0x2C, 0x00, 0x03]);        // runtime 0x214A5E: bn.j 0x214A61 (always "set" branch in 0x1120B, ports 1/2)
emit(Buffer.from([0xf4, 0, 0, 5]));    // op3d 0x14000005 - sync/flush before jumping into main
emit(bg(pc, 0x276CAF, false));         // bg.j original main entry
const inst = Buffer.concat(parts);
if (inst.length > 0x60) throw new Error('installer too large: ' + inst.length);
inst.copy(img, 0x32280);

// 3. stub at flash 0x322E0 (runtime 0x202260)
const sp = [];
let p = 0x202260;
const e = b => { sp.push(b); p += b.length; };
e(bg(p, 0x215CC7, true));                                   // call 0x124C7(port,1) (args set by caller: r3=r11, r4=1)
e(bt(0x22, 3, 11)); e(bt(0x26, 4, 1)); e(bg(p, 0x214A0B, true)); // 0x1120B(port,1) -> set bit6 of regs base+0x1103 / base+0x12E8
e(bt(0x22, 3, 11)); e(bt(0x26, 4, 7)); e(bn(0x14, 5, 0, 0xC0)); e(bg(p, 0x216042, true)); // 0x12842(port,7,0xC0) -> DPCD 0x00007 = 0xC0
e(bg(p, 0x21F283, false));                                  // return to loop (instruction after original call site)
const stub = Buffer.concat(sp);
if (stub.length > 0x60) throw new Error('stub too large: ' + stub.length);
stub.copy(img, 0x32280 + 0x60);

// 4. refresh container CRC
const c = crcMsb(img.subarray(0x30080, 0xD40BC));
img.writeUInt32LE(c, 0x10014);

// 5. verify the result before writing anything
const outHash = sha256(img);
if (outHash !== OUT_SHA256) {
  console.error('ERROR: patched image hash mismatch (internal error).');
  console.error('  got      sha256 ' + outHash);
  console.error('  expected sha256 ' + OUT_SHA256);
  console.error('Nothing was written.');
  process.exit(1);
}

fs.writeFileSync(outPath, img);
console.log('input  sha256 ' + inHash + ' OK');
console.log('installer len=' + inst.length + ' stub len=' + stub.length);
console.log('crc=0x' + c.toString(16).padStart(8, '0'));
console.log('output sha256 ' + outHash + ' OK -> ' + outPath);
