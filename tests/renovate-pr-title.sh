#!/usr/bin/env bash
#
# Contract test: Renovate PR titles show the version change.
#
# .renovate/semanticCommits.json5 renders minor, patch and digest updates as
# "(<current> ➔ <new>)", like home-operations/renovate-presets, and falls back
# to Renovate's default commitMessageExtra otherwise. This
# renders the title with Handlebars, the engine Renovate uses, the way
# Renovate's compileCommitMessage does (lib/workers/repository/updates/
# generate.ts): the default commitMessage template compiled three times, with
# whitespace collapsed and the first line lowercased for semantic commits.
# Majors, pins, range updates and groups of several dependencies keep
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
handlebars.registerHelper('and', (...args) => {
  args.pop();
  return args.every(Boolean);
});
handlebars.registerHelper('or', (...args) => {
  args.pop();
  return args.some(Boolean);
});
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
if (typeof extra !== 'string' || !extra.includes(`{{else}}${DEFAULT_EXTRA}{{/if}}`)) {
  errors.push("commitMessageExtra must fall back to Renovate's default");
}
if (typeof digestExtra !== 'string' || !digestExtra.includes(`{{else}}${DEFAULT_DIGEST_EXTRA}{{/if}}`)) {
  errors.push("digest.commitMessageExtra must fall back to Renovate's default");
}
for (const [name, preset] of Object.entries(presets)) {
  for (const rule of preset.packageRules ?? []) {
    if ('commitMessageExtra' in rule || 'commitMessageExtra' in (rule.group ?? {})) {
      errors.push(`${name}: a package rule overrides commitMessageExtra: ${rule.description ?? JSON.stringify(rule)}`);
    }
  }
  // A suffix can't follow the effective automerge setting (Renovate doesn't
  // expose it to templates), so no preset sets one.
  if ('commitMessageSuffix' in preset || 'commitMessageSuffix' in (preset.lockFileMaintenance ?? {}) ||
    (preset.packageRules ?? []).some((rule) => 'commitMessageSuffix' in rule)) {
    errors.push(`${name} sets commitMessageSuffix; titles carry no automerge marker`);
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
  depName: 'ghcr.io/foo/bar',
};
const minor = (from) => ({ ...image, commitMessageExtra: extra, updateType: 'minor', isSingleVersion: true, currentVersion: from, newVersion: '1.4.0', newValue: '1.4.0', prettyNewVersion: 'v1.4.0', prettyNewMajor: 'v1' });
const digest = (from) => ({ ...image, commitMessageExtra: digestExtra, updateType: 'digest', isDigest: true, currentDigestShort: from, newDigestShort: '4d5e6f7' });
const biome = (depName, from) => ({ commitMessagePrefix: 'build:', commitMessageTopic: '{{{groupName}}}', groupName: 'biome', depName, commitMessageExtra: extra, updateType: 'patch', isSingleVersion: true, currentVersion: from, newVersion: '2.6.10', newValue: '2.6.10', prettyNewVersion: 'v2.6.10' });
const cases = [
  ['minor update', [minor('1.2.3')], 'chore(container): update image ghcr.io/foo/bar (1.2.3 ➔ 1.4.0)'],
  [
    'action with a v prefix',
    [{ commitMessagePrefix: 'ci:', commitMessageTopic: 'action {{depName}}', depName: 'actions/checkout', commitMessageExtra: extra, updateType: 'minor', isSingleVersion: true, currentVersion: 'v4.2.0', newVersion: 'v4.3.0', newValue: 'v4.3.0', prettyNewVersion: 'v4.3.0' }],
    'ci: update action actions/checkout (v4.2.0 ➔ v4.3.0)',
  ],
  [
    'major update (unchanged)',
    [{ ...image, commitMessageExtra: extra, updateType: 'major', isMajor: true, isSingleVersion: true, currentVersion: '1.9.3', newVersion: '2.0.1', newValue: '2.0.1', prettyNewVersion: 'v2.0.1', prettyNewMajor: 'v2' }],
    'chore(container): update image ghcr.io/foo/bar to v2',
  ],
  ['digest update', [digest('0a1b2c3')], 'chore(container): update image ghcr.io/foo/bar (0a1b2c3 ➔ 4d5e6f7)'],
  [
    'one image in two files with different old digests (unchanged)',
    [digest('0a1b2c3'), digest('9f8e7d6')],
    'chore(container): update image ghcr.io/foo/bar to 4d5e6f7',
  ],
  [
    'digest pin (unchanged)',
    [{ ...image, commitMessageAction: 'Pin', commitMessageExtra: extra, updateType: 'pinDigest', isPinDigest: true, isSingleVersion: true, newValue: '1.2.3', newDigestShort: '4d5e6f7' }],
    'chore(container): pin image ghcr.io/foo/bar to 4d5e6f7',
  ],
  [
    'pin (unchanged)',
    [{ commitMessagePrefix: 'chore(deps):', commitMessageAction: 'Pin', commitMessageTopic: 'dependency {{depName}}', depName: 'foo', commitMessageExtra: extra, updateType: 'pin', isSingleVersion: true, currentVersion: '1.2.5', newVersion: '1.2.5', newValue: '1.2.5', prettyNewVersion: 'v1.2.5' }],
    'chore(deps): pin dependency foo to v1.2.5',
  ],
  [
    'range update (unchanged)',
    [{ commitMessagePrefix: 'fix(deps):', commitMessageTopic: 'dependency {{depName}}', depName: 'foo', commitMessageExtra: extra, updateType: 'major', isSingleVersion: false, currentVersion: '1.9.0', newVersion: '2.0.0', newValue: '^2.0.0' }],
    'fix(deps): update dependency foo to ^2.0.0',
  ],
  [
    'minor range update (unchanged)',
    [{ commitMessagePrefix: 'chore(deps):', commitMessageTopic: 'dependency {{depName}}', depName: 'node', commitMessageExtra: extra, updateType: 'minor', isSingleVersion: false, currentVersion: '1.2.3', newVersion: '1.4.0', newValue: '~1.4.0' }],
    'chore(deps): update dependency node to ~1.4.0',
  ],
  [
    'patch range update (unchanged)',
    [{ commitMessagePrefix: 'chore(deps):', commitMessageTopic: 'dependency {{depName}}', depName: 'node', commitMessageExtra: extra, updateType: 'patch', isSingleVersion: false, currentVersion: '1.2.3', newVersion: '1.2.4', newValue: '^1.2.4' }],
    'chore(deps): update dependency node to ^1.2.4',
  ],
  ['group, all from one version', [biome('biomejs/biome', '2.6.9'), biome('@biomejs/biome', '2.6.9')], 'build: update biome (2.6.9 ➔ 2.6.10)'],
  ['group, from different versions (unchanged)', [biome('biomejs/biome', '2.6.8'), biome('@biomejs/biome', '2.6.9')], 'build: update biome to v2.6.10'],
  [
    // Renovate deletes commitMessageExtra when a branch updates several
    // dependencies to different versions, and the group topic replaces the
    // dependency name.
    'group of several dependencies (unchanged)',
    [{ commitMessagePrefix: 'chore(deps):', commitMessageTopic: '{{{groupName}}}', groupName: 'all non-major dependencies' }],
    'chore(deps): update all non-major dependencies',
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
console.log('Renovate PR titles show the version change: OK');
JS
