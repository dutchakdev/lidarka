// node --test scripts/support/support-code.test.cjs  (no dependencies)
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');

const tool = require('./support-code.cjs');
const vector = require('./test-vector.json');
const SCRIPT = path.join(__dirname, 'support-code.cjs');

function tempDir() {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'lidarka-support-'));
}

test('base32 round-trips any bytes', () => {
  for (let length = 0; length <= 80; length += 1) {
    const bytes = crypto.randomBytes(length);
    assert.deepEqual(tool.decodeBase32(tool.encodeBase32(bytes)), bytes);
  }
  assert.equal(tool.encodeBase32(Buffer.from([0xff])), 'ZW');
  assert.equal(tool.encodeBase32(Buffer.from('f')), 'CR');
});

test('parsing ignores case, spaces and dashes, and reads O as 0 and I/L as 1', () => {
  const plain = vector.code.replace(/-/g, '');
  const messy = ` ${plain.toLowerCase().replace(/0/g, 'o').replace(/1/g, 'l').match(/.{1,7}/g).join(' - ')} `;
  assert.deepEqual(tool.decodeBase32(messy), tool.decodeBase32(vector.code));
  assert.equal(tool.decodeBase32('U'), null);
  assert.equal(tool.parseCode(vector.code.slice(0, -6)), null);
});

test('the committed test vector verifies with the TEST public key', () => {
  const keys = { [vector.testKeyId]: Buffer.from(vector.testPublicKey, 'base64') };
  const result = tool.verifyCode(vector.code, keys);
  assert.equal(result.ok, true);
  assert.equal(result.keyId, vector.testKeyId);
  assert.equal(result.channel, vector.channel);
  assert.equal(result.day, vector.issuedDay);
  assert.equal(result.codeId, vector.codeId);
  assert.equal(tool.verifyCode(vector.code, {}).error, 'unknownKey');
});

test('a tampered byte or a wrong key fails, a cut code is damaged', () => {
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');
  const { code } = tool.makeCode({ privateKey, keyId: 7, channel: tool.CHANNELS.patreon });
  const keys = { 7: tool.rawPublicKey(publicKey) };
  assert.equal(tool.verifyCode(code, keys).ok, true);

  const bytes = tool.decodeBase32(code);
  for (const index of [0, 3, 8, 20, 74]) {
    const tampered = Buffer.from(bytes);
    tampered[index] ^= 0x01;
    const result = tool.verifyCode(tool.encodeBase32(tampered), keys);
    assert.equal(result.ok, false, `byte ${index}`);
  }
  const other = crypto.generateKeyPairSync('ed25519').publicKey;
  assert.equal(tool.verifyCode(code, { 7: tool.rawPublicKey(other) }).error, 'invalid');
  assert.equal(tool.verifyCode(code.slice(0, 50), keys).error, 'damaged');
});

test('codes are 120 symbols in groups of 5 and links carry them', () => {
  const { privateKey } = crypto.generateKeyPairSync('ed25519');
  const { code, link } = tool.makeCode({ privateKey, keyId: 1, channel: 1, now: new Date(Date.UTC(2026, 0, 1)) });
  assert.match(code, /^([0-9A-HJKMNP-TV-Z]{5}-){23}[0-9A-HJKMNP-TV-Z]{5}$/);
  assert.equal(link, `lidarka://support/redeem?code=${code}`);
  assert.equal(tool.issuedDay(new Date(Date.UTC(2026, 0, 1, 23))), 0);
  assert.equal(tool.issuedDay(new Date(Date.UTC(2026, 11, 5))), 338);
});

test('keygen writes a 0600 key, refuses to overwrite, prints only the public key', () => {
  const dir = tempDir();
  const env = { ...process.env, LIDARKA_SUPPORT_DIR: dir };
  const run = spawnSync(process.execPath, [SCRIPT, 'keygen', '--key-id', '3'], { env, encoding: 'utf8' });
  assert.equal(run.status, 0, run.stderr);
  const file = path.join(dir, 'support-signing-3.pem');
  assert.equal(fs.statSync(file).mode & 0o777, 0o600);
  const printed = run.stdout.trim();
  assert.equal(Buffer.from(printed, 'base64').length, 32);
  assert.ok(!run.stdout.includes('PRIVATE') && !run.stderr.includes('PRIVATE'));
  const pem = fs.readFileSync(file, 'utf8');
  assert.ok(!run.stdout.includes(pem.split('\n')[1]));
  assert.equal(tool.rawPublicKey(crypto.createPublicKey(crypto.createPrivateKey(pem))).toString('base64'), printed);

  const again = spawnSync(process.execPath, [SCRIPT, 'keygen', '--key-id', '3'], { env, encoding: 'utf8' });
  assert.notEqual(again.status, 0);
  assert.equal(fs.readFileSync(file, 'utf8'), pem);
});

test('issue prints a verifiable code and its link and logs it without the key', () => {
  const dir = tempDir();
  const env = { ...process.env, LIDARKA_SUPPORT_DIR: dir };
  const publicKey = execFileSync(process.execPath, [SCRIPT, 'keygen', '--key-id', '4'], { env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
  const out = execFileSync(process.execPath, [SCRIPT, 'issue', '--key-id', '4', '--channel', 'patreon', '--note', 'test\tpatron'], { env, encoding: 'utf8' });
  const [code, link] = out.trim().split('\n');
  assert.equal(link, tool.redeemLink(code));
  const result = tool.verifyCode(code, { 4: Buffer.from(publicKey, 'base64') });
  assert.equal(result.ok, true);
  assert.equal(result.channel, tool.CHANNELS.patreon);

  const log = fs.readFileSync(path.join(dir, 'issued-codes.tsv'), 'utf8').trim().split('\n');
  assert.equal(log[0], 'issued_at\tkey_id\tchannel\tcode_id\tnote');
  const fields = log[1].split('\t');
  assert.deepEqual(fields.slice(1), ['4', 'patreon', result.codeId, 'test patron']);
  const pem = fs.readFileSync(path.join(dir, 'support-signing-4.pem'), 'utf8');
  assert.ok(!log.join('\n').includes(pem.split('\n')[1]));

  const unknown = spawnSync(process.execPath, [SCRIPT, 'issue', '--key-id', '4', '--channel', 'paypal'], { env, encoding: 'utf8' });
  assert.notEqual(unknown.status, 0);
});
