#!/usr/bin/env node
// Lidarka supporter codes: the owner's offline issuer (docs/dev/support-purchase.md, «Код підтримки»).
// Node's built-in Ed25519, no dependencies. The format matches Packages/LidarkaCore/Sources/ScanCore/SupportCode.swift.
//
//   node scripts/support/support-code.cjs keygen --key-id 1
//       Writes the private key to ~/.config/lidarka/support-signing-1.pem (mode 0600, never overwritten)
//       and prints only the public key (raw 32 bytes, base64) for the app's key table.
//   node scripts/support/support-code.cjs issue --key-id 1 --channel patreon [--note "May 2027 patron"]
//       Prints the code and its lidarka:// link; appends date, key id, channel, code id and note to
//       ~/.config/lidarka/issued-codes.tsv. Never prints or logs the private key.
//
// LIDARKA_SUPPORT_DIR overrides ~/.config/lidarka (the tests use a temporary directory).
'use strict';

const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const VERSION = 1;
const PAYLOAD_LENGTH = 11;
const SIGNATURE_LENGTH = 64;
const BYTE_LENGTH = PAYLOAD_LENGTH + SIGNATURE_LENGTH;
const EPOCH_MS = Date.UTC(2026, 0, 1);
const DAY_MS = 86_400_000;
const CHANNELS = { patreon: 1 };
const ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

function supportDir() {
  return process.env.LIDARKA_SUPPORT_DIR || path.join(os.homedir(), '.config', 'lidarka');
}

function keyPath(keyId) {
  return path.join(supportDir(), `support-signing-${keyId}.pem`);
}

// Crockford base32, big-endian bits, no padding, no check symbol.
function encodeBase32(bytes) {
  let out = '';
  let buffer = 0;
  let bits = 0;
  for (const byte of bytes) {
    buffer = ((buffer << 8) | byte) & 0xfff;
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      out += ALPHABET[(buffer >> bits) & 0x1f];
    }
  }
  if (bits > 0) out += ALPHABET[(buffer << (5 - bits)) & 0x1f];
  return out;
}

// Tolerant: any case, dashes and whitespace skipped, O → 0, I/L → 1. Returns null when damaged.
function decodeBase32(text) {
  const bytes = [];
  let buffer = 0;
  let bits = 0;
  for (const raw of text) {
    if (raw === '-' || /\s/.test(raw)) continue;
    let ch = raw.toUpperCase();
    if (ch === 'O') ch = '0';
    if (ch === 'I' || ch === 'L') ch = '1';
    const value = ALPHABET.indexOf(ch);
    if (value < 0 || ch.length !== 1) return null;
    buffer = ((buffer << 5) | value) & 0xfff;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      bytes.push((buffer >> bits) & 0xff);
    }
  }
  if ((buffer & ((1 << bits) - 1)) !== 0) return null;
  return Buffer.from(bytes);
}

function group(symbols) {
  return symbols.match(/.{1,5}/g).join('-');
}

function issuedDay(now) {
  const day = Math.floor((now.getTime() - EPOCH_MS) / DAY_MS);
  if (day < 0 || day > 0xffff) throw new Error(`the date ${now.toISOString()} is outside the code's day range`);
  return day;
}

function buildPayload({ keyId, channel, day, codeId }) {
  if (codeId.length !== 6) throw new Error('the code id is 6 bytes');
  return Buffer.concat([Buffer.from([VERSION, keyId, channel, day >> 8, day & 0xff]), codeId]);
}

function makeCode({ privateKey, keyId, channel, now = new Date(), codeId = crypto.randomBytes(6) }) {
  const payload = buildPayload({ keyId, channel, day: issuedDay(now), codeId });
  const signature = crypto.sign(null, payload, privateKey);
  const code = group(encodeBase32(Buffer.concat([payload, signature])));
  return { code, link: redeemLink(code), codeId: codeId.toString('hex'), payload, signature };
}

function redeemLink(code) {
  return `lidarka://support/redeem?code=${encodeURIComponent(code)}`;
}

function parseCode(text) {
  const bytes = decodeBase32(text);
  if (!bytes || bytes.length !== BYTE_LENGTH || bytes[0] !== VERSION) return null;
  return {
    keyId: bytes[1],
    channel: bytes[2],
    day: (bytes[3] << 8) | bytes[4],
    codeId: bytes.subarray(5, PAYLOAD_LENGTH).toString('hex'),
    payload: bytes.subarray(0, PAYLOAD_LENGTH),
    signature: bytes.subarray(PAYLOAD_LENGTH),
  };
}

function rawPublicKey(publicKey) {
  // The JWK `x` of an Ed25519 key is its raw 32 bytes (RFC 8037), base64url.
  return Buffer.from(publicKey.export({ format: 'jwk' }).x, 'base64url');
}

function publicKeyFromRaw(raw) {
  return crypto.createPublicKey({ key: { kty: 'OKP', crv: 'Ed25519', x: Buffer.from(raw).toString('base64url') }, format: 'jwk' });
}

function verifyCode(text, rawPublicKeys) {
  const parsed = parseCode(text);
  if (!parsed) return { ok: false, error: 'damaged' };
  const raw = rawPublicKeys[parsed.keyId];
  if (!raw) return { ok: false, error: 'unknownKey' };
  const ok = crypto.verify(null, parsed.payload, publicKeyFromRaw(raw), parsed.signature);
  return ok ? { ok: true, ...parsed } : { ok: false, error: 'invalid' };
}

function parseKeyId(value) {
  const keyId = Number(value);
  if (!Number.isInteger(keyId) || keyId < 0 || keyId > 255) throw new Error('--key-id must be an integer 0…255');
  return keyId;
}

function keygen({ keyId }) {
  const file = keyPath(keyId);
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');
  const pem = privateKey.export({ format: 'pem', type: 'pkcs8' });
  // `wx`: fails if the file exists, so a key is never overwritten.
  fs.writeFileSync(file, pem, { mode: 0o600, flag: 'wx' });
  fs.chmodSync(file, 0o600);
  return { file, publicKey: rawPublicKey(publicKey).toString('base64') };
}

function issue({ keyId, channelName, note = '', now = new Date() }) {
  const channel = CHANNELS[channelName];
  if (!channel) throw new Error(`unknown channel "${channelName}" (known: ${Object.keys(CHANNELS).join(', ')})`);
  const privateKey = crypto.createPrivateKey(fs.readFileSync(keyPath(keyId)));
  const result = makeCode({ privateKey, keyId, channel, now });
  const clean = String(note).replace(/[\t\r\n]+/g, ' ').trim();
  const line = [now.toISOString(), keyId, channelName, result.codeId, clean].join('\t') + '\n';
  const log = path.join(supportDir(), 'issued-codes.tsv');
  if (!fs.existsSync(log)) fs.writeFileSync(log, 'issued_at\tkey_id\tchannel\tcode_id\tnote\n', { mode: 0o600 });
  fs.appendFileSync(log, line);
  return { code: result.code, link: result.link, codeId: result.codeId };
}

function parseArgs(argv) {
  const [command, ...rest] = argv;
  const options = {};
  for (let i = 0; i < rest.length; i += 1) {
    const name = rest[i];
    if (!name.startsWith('--')) throw new Error(`unexpected argument ${name}`);
    const value = rest[i + 1];
    if (value === undefined || value.startsWith('--')) throw new Error(`${name} needs a value`);
    options[name.slice(2)] = value;
    i += 1;
  }
  return { command, options };
}

function main(argv) {
  const { command, options } = parseArgs(argv);
  if (command === 'keygen') {
    const { file, publicKey } = keygen({ keyId: parseKeyId(options['key-id']) });
    process.stderr.write(`Private key written to ${file} (0600). Back it up offline; never commit it.\n`);
    process.stdout.write(`${publicKey}\n`);
  } else if (command === 'issue') {
    const { code, link } = issue({
      keyId: parseKeyId(options['key-id']), channelName: options.channel || 'patreon', note: options.note,
    });
    process.stdout.write(`${code}\n${link}\n`);
  } else {
    process.stderr.write('usage: support-code.cjs keygen --key-id N | issue --key-id N --channel patreon [--note TEXT]\n');
    process.exitCode = 2;
  }
}

if (require.main === module) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    process.stderr.write(`support-code: ${error.message}\n`);
    process.exitCode = 1;
  }
}

module.exports = {
  encodeBase32, decodeBase32, buildPayload, makeCode, parseCode, verifyCode, rawPublicKey, publicKeyFromRaw,
  keygen, issue, redeemLink, issuedDay, CHANNELS, BYTE_LENGTH,
};
