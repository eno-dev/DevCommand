// Release decisions run without Apple credentials. Only the publish job gets write permission.
const { execFileSync } = require('node:child_process');
const { createHash } = require('node:crypto');
const { readFileSync, appendFileSync } = require('node:fs');
const { strict: assert } = require('node:assert');

const repo = 'eno-dev/DevCommand';
const versionPattern = /^(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})$/;
const dmg = 'DevCommand.dmg';

function plan({ event, ref, version = '' }, changelog) {
  const tagPush = event === 'push' && ref.startsWith('refs/tags/v');
  const onMain = ref === 'refs/heads/main' && ['push', 'workflow_dispatch'].includes(event);
  assert(tagPush || onMain, 'Only main or a pushed version tag can run Release');
  const requested = tagPush ? ref.slice('refs/tags/v'.length) : version;
  const publish = tagPush || (event === 'workflow_dispatch' && requested !== '');
  const section = changelog.split(/^## /m).find(part => /^\[\d/.test(part));
  const current = section?.match(/^\[([^\]]+)\]/)?.[1];
  assert(versionPattern.test(current), 'Add a version heading to CHANGELOG.md');
  assert(!publish || requested === current, 'Release must match the newest CHANGELOG.md version');
  const notes = section.split('\n').slice(1).join('\n').trim();
  assert(notes, 'Release notes are empty');
  return { version: current, publish, notes };
}

function publish(api, version, sha, event, digest) {
  const tag = 'v' + version;
  const latest = api.latest();
  assert(latest.startsWith('v') && versionPattern.test(latest.slice(1)), 'Unexpected latest release');
  const parts = s => s.split('.').map(Number);
  const diff = parts(version).map((n, i) => n - parts(latest.slice(1))[i]);
  assert(diff.find(n => n !== 0) > 0, 'Version must be newer than ' + latest);
  assert(!api.exists(), 'A release or draft already exists for ' + tag);
  if (event === 'workflow_dispatch' && api.tag() === null) api.createTag();
  assert.equal(api.tag(), sha, 'Tag missing or changed since the build');
  api.createDraft();
  assert.equal(api.assetDigest(), digest, 'GitHub checksum mismatch. Left the release in draft.');
  assert.equal(api.tag(), sha, 'Tag changed while uploading');
  api.publish();
}

function github(tag, sha, notes) {
  const gh = (...args) => execFileSync('gh', args, {encoding:'utf8'}).trim();
  const api = (path, ...args) => JSON.parse(gh('api', 'repos/' + repo + '/' + path, ...args));
  let draftID;
  return {
    latest: () => api('releases/latest').tag_name,
    exists: () => api('releases?per_page=100','--paginate','--slurp').flat().some(r => r.tag_name === tag),
    tag() {
      const ref = api('git/matching-refs/tags/' + tag).find(r => r.ref === 'refs/tags/' + tag);
      if (!ref) return null;
      const obj = ref.object.type === 'tag' ? api('git/tags/' + ref.object.sha).object : ref.object;
      assert.equal(obj.type, 'commit');
      return obj.sha;
    },
    createTag: () => api('git/refs', '-f', 'ref=refs/tags/' + tag, '-f', 'sha=' + sha),
    createDraft() {
      gh('release', 'create', tag, dmg, '--draft', '--verify-tag', '--repo', repo,
        '--title', 'DevCommand ' + tag.slice(1), '--notes', notes);
      const draft = JSON.parse(gh('release', 'view', tag, '--repo', repo, '--json', 'databaseId,isDraft'));
      assert(draft.isDraft && draft.databaseId);
      draftID = draft.databaseId;
    },
    assetDigest: () => api('releases/' + draftID).assets.find(a => a.name === dmg && a.state === 'uploaded')?.digest,
    publish() {
      const published = api('releases/' + draftID, '--method', 'PATCH', '-F', 'draft=false', '-f', 'make_latest=true');
      assert(!published.draft && published.tag_name === tag);
      console.log('Published ' + published.html_url);
    }
  };
}

function main(mode, env) {
  const { GITHUB_REPOSITORY, GITHUB_EVENT_NAME: event, GITHUB_REF: ref, GITHUB_SHA: sha } = env;
  assert.equal(GITHUB_REPOSITORY, repo);
  assert.equal(execFileSync('git', ['rev-parse', 'HEAD'], {encoding:'utf8'}).trim(), sha);
  execFileSync('git', ['merge-base','--is-ancestor', sha, 'refs/remotes/origin/main']);
  const result = plan({ event, ref, version: env.REQUESTED_VERSION }, readFileSync('CHANGELOG.md','utf8'));
  if (mode === 'plan') {
    console.log((result.publish ? 'Release ' : 'Signing check only for ') + result.version);
    appendFileSync(env.GITHUB_OUTPUT, 'version=' + result.version + '\npublish=' + result.publish + '\n');
    return;
  }
  assert(mode === 'publish' && result.publish, 'Validation runs cannot publish');
  const digest = 'sha256:' + createHash('sha256').update(readFileSync(dmg)).digest('hex');
  assert.equal(digest, env.EXPECTED_DIGEST, 'Downloaded artifact differs from signed DMG');
  publish(github('v' + result.version, sha, result.notes), result.version, sha, event, digest);
}

if (require.main === module) main(process.argv[2], process.env);
module.exports = { plan, publish };
