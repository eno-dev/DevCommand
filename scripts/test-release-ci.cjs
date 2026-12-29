// Run with node --test scripts/test-release-ci.cjs. Never contacts GitHub or Apple.
const test = require('node:test');
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const { mkdtempSync, writeFileSync, readFileSync, readdirSync, mkdirSync, rmSync } = require('node:fs');
const { join } = require('node:path');
const { tmpdir } = require('node:os');

const sha = 'b'.repeat(40);
const next = '0.6.0';
const notes = '## [Unreleased]\n\n## [0.6.0] - 2026-12-30\n\n- Useful change\n\n## [0.5.0]\n- Older\n';
const release = () => require('./release-ci.cjs');
const main = { ref: 'refs/heads/main', event: 'workflow_dispatch', version: '' };
const pushed = { ref: 'refs/tags/v0.6.0', event: 'push' };

test('CI can run without the ARM queue and only a separate publish job has write access', () => {
  const workflow = name => readFileSync(join(__dirname, '../.github/workflows/',name+'.yml'), 'utf8');
  const ci = workflow('ci'), rel = workflow('release');
  for (const file of [ci, rel]) {
    assert.match(file, /runs-on: macos-26-intel/);
    assert.doesNotMatch(file, /uses: [^@\n]+@(?![0-9a-f]{40}\b)/);
    assert.match(file, /persist-credentials: false/);
  }
  assert.match(rel, /DEVCOMMAND_ARCH: arm64/);
  assert.match(rel, /environment: release/);
  const [before, publish] = rel.split('\n  publish:\n');
  assert.doesNotMatch(before,/contents: write/);
  assert.match(publish, /contents: write/);
  assert.doesNotMatch(publish, /secrets\./);
  assert.match(publish, /outputs.publish == 'true'/);
  assert.ok(before.indexOf('swift test') >= 0 && before.indexOf('swift test') < before.indexOf('secrets.MACOS_CERT_P12_BASE64'));
  assert.doesNotMatch(ci, /\bsecrets\.[A-Z_]+|contents: write/);
});

test('main validation and blank dispatch never publish, explicit versions and tags do', () => {
  const { plan } = release();
  for (const event of ['push','workflow_dispatch']) {
    assert.deepEqual(plan({...main, event}, notes), {version:next, publish:false, notes:'- Useful change'});
  }
  for (const request of [pushed, {...main,version:next}]) {
    assert.deepEqual(plan(request,notes), {version:next, publish:true, notes:'- Useful change'});
  }
});

test('no branch, tag or release-note ambiguity', () => {
  const { plan } = release();
  for (const request of [
    {...main,ref:'refs/heads/feature'}, {...main,event:'pull_request'},
    {...main,version:'0.5.0'}, {...main,version:'0.6.0\npublish=true'},
    {...pushed,ref:'refs/tags/v0.6.0-rc1'}, {...pushed,ref:'refs/tags/v00.6.0'},
    {...pushed,event:'workflow_dispatch'}
  ]) assert.throws(()=>plan(request,notes));
  assert.throws(()=>plan(pushed,'## [0.6.0]\n\n## [0.5.0]\n- previous'));
});

function fakeGitHub({tag=sha, latest='v0.5.0', digest='sha256:expected', draft=false}={}) {
  const writes=[];
  return { writes, api:{
    latest:()=>latest, tag:()=>tag, exists:()=>draft,
    createTag:()=>{ writes.push('tag'); tag=sha; },
    createDraft:()=>{ writes.push('draft'); },
    assetDigest:()=>digest, publish:()=>{ writes.push('publish'); },
  }};
}
test('tag push preserves the original tag, dispatch can create one after signing', () => {
  const { publish } = release();
  for (const [tag,request,expected] of [[sha,pushed,['draft','publish']],[null,main,['tag','draft','publish']]]) {
    const {api,writes}=fakeGitHub({tag});
    publish(api, next, sha, request.event, 'sha256:expected');
    assert.deepEqual(writes,expected);
  }
});

test('moved or missing tag, existing release, old version and incorrect digest fail closed', () => {
  const { publish } = release();
  for (const options of [{tag:null},{tag:'a'.repeat(40)},{draft:true},{latest:'v0.10.0'},{latest:'v0.6.0'},{digest:'mismatch'}]) {
    const {api,writes}=fakeGitHub(options);
    assert.throws(()=>publish(api,next,sha,'push','sha256:expected'));
    assert.deepEqual(writes, options.digest ? ['draft'] : []);
  }
});

function sign(t, overrides) {
  const cwd=mkdtempSync(join(tmpdir(),'devcommand-test-'));
  t.after(()=>rmSync(cwd,{recursive:true,force:true}));
  mkdirSync(join(cwd,'scripts'));
  const stub=(file,body)=>writeFileSync(join(cwd,file),'#!/bin/sh\nset -eu\n'+body+'\n',{mode:0o700});
  stub('security', 'case "$1" in\n'+
    'import) test "$BAD" != cert;;\n'+
    'find-identity) echo "  1) ABC \\"Developer ID Application: Test ($TEAM)\\"";;\n'+
    'list-keychains) echo "    \\"$HOME/login.keychain-db\\"";;\n'+
    'delete-keychain) echo removed >> log;;\n'+
    'esac');
  stub('xcrun','test "$1" = notarytool && test "$2" = history && test "$BAD" != auth');
  stub('scripts/release.sh','test "$2" = --no-publish && test -s "$ASC_KEY_PATH" && test "$DEVCOMMAND_PREBUILT" = 1 && test -z "$'+'{MACOS_CERT_PASSWORD-}" || exit 1\necho signed >> log');
  writeFileSync(join(cwd,'log'),'');
  const proc=spawnSync('/bin/zsh',[join(__dirname,'sign-release.sh'),next],{cwd,encoding:'utf8',env:{
    HOME:cwd, PATH:cwd+':/usr/bin:/bin', GITHUB_ACTIONS:'true', RUNNER_TEMP:cwd, BAD:'', TEAM:'PZ3DBS52XD',
    MACOS_CERT_P12_BASE64:'ZmFrZQ==', MACOS_CERT_PASSWORD:'test-only-do-not-log',
    ASC_KEY_P8_BASE64:'ZmFrZQ==', ASC_KEY_ID:'A1B2C3D4E5', ASC_ISSUER_ID:'00000000-0000-0000-0000-000000000000',...overrides
  }});
  const output=proc.stdout+proc.stderr;
  assert.doesNotMatch(output,/test-only-do-not-log|ZmFrZQ==/);
  assert.deepEqual(readdirSync(cwd).sort(),['log','scripts','security','xcrun']);
  return {status:proc.status,output,log:readFileSync(join(cwd,'log'),'utf8')};
}
test('missing secrets are named before any keychain work',t=>{
  const r=sign(t,{ASC_KEY_ID:'',MACOS_CERT_PASSWORD:''});
  assert.notEqual(r.status,0);
  assert.match(r.output,/ASC_KEY_ID/);assert.match(r.output,/MACOS_CERT_PASSWORD/);
  assert.equal(r.log,'');
});
test('rejected import, wrong team or notary authorization stop signing and dispose of the CI keychain',t=>{
  for(const bad of [{BAD:'cert'},{TEAM:'WRONGTEAM0'},{BAD:'auth'}]) {
    const r=sign(t,bad);
    assert.notEqual(r.status,0);assert.equal(r.log,'removed\n',r.output);
  }
});
test('valid credentials sign once without publishing and remove the temporary keychain',t=>{
  const r=sign(t,{});
  assert.equal(r.status,0,r.output);assert.equal(r.log,'signed\nremoved\n');
});
