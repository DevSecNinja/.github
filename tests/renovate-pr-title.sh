#!/usr/bin/env bash
#
# Contract test: Renovate PR titles show the version an update comes from.
#
# .renovate/semanticCommits.json5 keeps Renovate's default commitMessageExtra
# and puts "from <current>" in front of it (and of the digest default). This
# renders the title with Handlebars, the engine Renovate uses, the way
# Renovate's compileCommitMessage does (lib/workers/repository/updates/
# generate.ts): the default commitMessage template compiled three times, with
# whitespace collapsed and the first line lowercased for semantic commits.
# Majors, digest pins, range updates and groups of several dependencies keep
# their current title, and so does a PR whose updates come from different
# versions. Renovate also renders the extra per update, without `upgrades`,
# to tell targets apart; that render must stay Renovate's default, or it
# drops the target from the title and recreates closed PRs.

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# renovate: datasource=npm depName=handlebars
handlebars_version="4.7.10"

fail() {
    echo "error: $*" >&2
    exit 1
}

command -v pyjson5 >/dev/null 2>&1 || fail "'pyjson5' not found on PATH. Run via 'mise run test'."
command -v node >/dev/null 2>&1 || fail "'node' not found on PATH. Run via 'mise run test'."
command -v npm >/dev/null 2>&1 || fail "'npm' not found on PATH. Run via 'mise run test'."

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
npm install --silent --no-audit --no-fund --no-save --prefix "${work}" "handlebars@${handlebars_version}" >/dev/null ||
    fail "could not install handlebars@${handlebars_version}"

presets="{"
for file in "${repo_root}"/.renovate/*.json5; do
    presets+="\"$(basename "${file}")\": $(pyjson5 --as-json "${file}" | tr -d '\r'),"
done
presets="${presets%,}}"

PRESETS="${presets}" NODE_PATH="${work}/node_modules" node - <<'JS'
const handlebars = require('handlebars');

const presets = JSON.parse(process.env.PRESETS);
const config = presets['semanticCommits.json5'];
const errors = [];

// Renovate's defaults (lib/config/options/index.ts).
const DEFAULT_EXTRA =
  'to {{#if isPinDigest}}{{{newDigestShort}}}{{else}}{{#if isMajor}}{{prettyNewMajor}}{{else}}{{#if isSingleVersion}}{{prettyNewVersion}}{{else}}{{#if newValue}}{{{newValue}}}{{else}}{{{newDigestShort}}}{{/if}}{{/if}}{{/if}}{{/if}}';
const DEFAULT_DIGEST_EXTRA = 'to {{newDigestShort}}';
const COMMIT_MESSAGE =
  '{{{commitMessagePrefix}}} {{{commitMessageAction}}} {{{commitMessageTopic}}} {{{commitMessageExtra}}} {{{commitMessageSuffix}}}';

// Renovate's helpers that the templates use (lib/util/template/index.ts).
const toArray = (value) => (Array.isArray(value) ? value : [value]);
handlebars.registerHelper('replace', (find, replace, context) =>
  (context ?? '').replace(new RegExp(find, 'g'), replace),
);
handlebars.registerHelper('equals', (arg1, arg2) => arg1 === arg2);
handlebars.registerHelper('lookupArray', (obj, key, options) =>
  toArray(obj)
    .filter((element) => !handlebars.Utils.isEmpty(element))
    .map((element) => options.lookupProperty(element, key))
    .filter((value) => value !== undefined),
);
handlebars.registerHelper('distinct', (obj) => {
  const seen = new Set();
  return toArray(obj).filter((value) => {
    const str = JSON.stringify(value);
    if (seen.has(str)) {
      return false;
    }
    seen.add(str);
    return true;
  });
});

const extra = config.commitMessageExtra;
const digestExtra = config.digest?.commitMessageExtra;
if (typeof extra !== 'string' || !extra.endsWith(DEFAULT_EXTRA)) {
  errors.push("commitMessageExtra must keep Renovate's default after the from part");
}
if (typeof digestExtra !== 'string' || !digestExtra.endsWith(DEFAULT_DIGEST_EXTRA)) {
  errors.push("digest.commitMessageExtra must keep Renovate's default after the from part");
}
for (const [name, preset] of Object.entries(presets)) {
  for (const rule of preset.packageRules ?? []) {
    if ('commitMessageExtra' in rule || 'commitMessageExtra' in (rule.group ?? {})) {
      errors.push(`${name}: a package rule overrides commitMessageExtra: ${rule.description ?? JSON.stringify(rule)}`);
    }
  }
  if (name !== 'semanticCommits.json5' && ('commitMessageExtra' in preset || 'commitMessageExtra' in (preset.digest ?? {}))) {
    errors.push(`${name} sets commitMessageExtra; keep the title template in semanticCommits.json5`);
  }
}

const render = (template, context) => handlebars.compile(template, { noEscape: true })(context);

// generate.ts compileCommitMessage, on the branch config: the first update
// plus `upgrades`, every update in the PR.
function title(updates) {
  const context = { commitMessageAction: 'Update', commitMessageSuffix: '', ...updates[0], upgrades: updates };
  let message = COMMIT_MESSAGE;
  for (let i = 0; i < 3; i++) {
    message = render(message, context);
  }
  message = message.trim().replace(/\s+/g, ' ').replace(/to vv(\d)/, 'to v$1');
  return message.toLowerCase();
}

const image = {
  commitMessagePrefix: 'chore(container):',
  commitMessageTopic: 'image {{depName}}',
  commitMessageSuffix: '[automerge]',
  depName: 'ghcr.io/foo/bar',
};
const minor = (from) => ({ ...image, commitMessageExtra: extra, isSingleVersion: true, displayFrom: from, displayTo: '1.4.0', newValue: '1.4.0', prettyNewVersion: 'v1.4.0', prettyNewMajor: 'v1' });
const digest = (from) => ({ ...image, commitMessageExtra: digestExtra, isDigest: true, currentDigestShort: from, newDigestShort: '4d5e6f7', displayFrom: from, displayTo: '4d5e6f7' });
const biome = (depName, from) => ({ commitMessagePrefix: 'build:', commitMessageTopic: '{{{groupName}}}', groupName: 'biome', depName, commitMessageExtra: extra, isSingleVersion: true, displayFrom: from, displayTo: '2.6.10', newValue: '2.6.10', prettyNewVersion: 'v2.6.10' });
const cases = [
  ['minor update', [minor('1.2.3')], 'chore(container): update image ghcr.io/foo/bar from v1.2.3 to v1.4.0 [automerge]'],
  [
    'action with a v prefix',
    [{ commitMessagePrefix: 'ci:', commitMessageTopic: 'action {{depName}}', depName: 'actions/checkout', commitMessageExtra: extra, isSingleVersion: true, displayFrom: 'v4.2.0', displayTo: 'v4.3.0', newValue: 'v4.3.0', prettyNewVersion: 'v4.3.0' }],
    'ci: update action actions/checkout from v4.2.0 to v4.3.0',
  ],
  [
    'major update (unchanged)',
    [{ ...image, commitMessageSuffix: '', commitMessageExtra: extra, isMajor: true, isSingleVersion: true, displayFrom: '1.9.3', displayTo: '2.0.1', newValue: '2.0.1', prettyNewVersion: 'v2.0.1', prettyNewMajor: 'v2' }],
    'chore(container): update image ghcr.io/foo/bar to v2',
  ],
  ['digest update', [digest('0a1b2c3')], 'chore(container): update image ghcr.io/foo/bar from 0a1b2c3 to 4d5e6f7 [automerge]'],
  [
    'one image in two files with different old digests (unchanged)',
    [digest('0a1b2c3'), digest('9f8e7d6')],
    'chore(container): update image ghcr.io/foo/bar to 4d5e6f7 [automerge]',
  ],
  [
    'digest pin (unchanged)',
    [{ ...image, commitMessageAction: 'Pin', commitMessageExtra: extra, isPinDigest: true, isSingleVersion: true, displayFrom: '', displayTo: '4d5e6f7', newValue: '1.2.3', newDigestShort: '4d5e6f7' }],
    'chore(container): pin image ghcr.io/foo/bar to 4d5e6f7 [automerge]',
  ],
  [
    'range update (unchanged)',
    [{ commitMessagePrefix: 'fix(deps):', commitMessageTopic: 'dependency {{depName}}', depName: 'foo', commitMessageExtra: extra, isSingleVersion: false, displayFrom: '^1.0.0', displayTo: '^2.0.0', newValue: '^2.0.0' }],
    'fix(deps): update dependency foo to ^2.0.0',
  ],
  ['group, all from one version', [biome('biomejs/biome', '2.6.9'), biome('@biomejs/biome', '2.6.9')], 'build: update biome from v2.6.9 to v2.6.10'],
  ['group, from different versions (unchanged)', [biome('biomejs/biome', '2.6.8'), biome('@biomejs/biome', '2.6.9')], 'build: update biome to v2.6.10'],
  [
    // Renovate deletes commitMessageExtra when a branch updates several
    // dependencies to different versions, and the group topic replaces the
    // dependency name.
    'group of several dependencies (unchanged)',
    [{ commitMessagePrefix: 'chore(deps):', commitMessageTopic: '{{{groupName}}}', commitMessageSuffix: '[automerge]', groupName: 'all non-major dependencies' }],
    'chore(deps): update all non-major dependencies [automerge]',
  ],
];
for (const [name, updates, want] of cases) {
  const got = title(updates);
  if (got !== want) {
    errors.push(`${name}: want "${want}", got "${got}"`);
  }
  // generate.ts renders the extra per update, without `upgrades`, to compare targets.
  for (const update of updates.filter((u) => u.commitMessageExtra)) {
    const fallback = update.isDigest ? DEFAULT_DIGEST_EXTRA : DEFAULT_EXTRA;
    const perUpdate = render(update.commitMessageExtra, update);
    if (perUpdate !== render(fallback, update)) {
      errors.push(`${name}: the per-update extra must stay Renovate's default, got "${perUpdate}"`);
    }
  }
}

if (errors.length) {
  console.error(`error: Renovate PR titles:\n  ${errors.join('\n  ')}`);
  process.exit(1);
}
console.log('Renovate PR titles show the from version: OK');
JS
