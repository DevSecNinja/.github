# Changelog

All notable changes to this project will be documented in this file.

## [7.0.0](https://github.com/DevSecNinja/.github/compare/v6.5.0...v7.0.0) (2027-01-02)


### ⚠ BREAKING CHANGES

* **notify-irm:** remove the notify-irm action ([#834](https://github.com/DevSecNinja/.github/issues/834))

### 🚀 Features

* **notify-irm:** remove the notify-irm action ([#834](https://github.com/DevSecNinja/.github/issues/834)) ([b65b32b](https://github.com/DevSecNinja/.github/commit/b65b32bc7585ee0d4dd10045214cbaf2ff6b3708))


### 🐛 Bug Fixes

* **deps:** update all non-major dependencies ([#860](https://github.com/DevSecNinja/.github/issues/860)) ([b4fe874](https://github.com/DevSecNinja/.github/commit/b4fe8748231cfc534f4de731fdc3eed095f324ef))
* **github-release:** update mise ([#862](https://github.com/DevSecNinja/.github/issues/862)) ([daa1e18](https://github.com/DevSecNinja/.github/commit/daa1e18c7a836ac432ac07d0a36b502f7c59dfc0))

## [6.5.0](https://github.com/DevSecNinja/.github/compare/v6.4.0...v6.5.0) (2027-01-01)


### 🚀 Features

* **config-sync:** bootstrap .lefthook.toml so every repo runs the shared hooks ([#852](https://github.com/DevSecNinja/.github/issues/852)) ([0e4fba5](https://github.com/DevSecNinja/.github/commit/0e4fba5347b43c02ccef6726db1651afe9283fe2))
* **config-sync:** replace Renovate's bare onboarding renovate.json ([#839](https://github.com/DevSecNinja/.github/issues/839)) ([088293c](https://github.com/DevSecNinja/.github/commit/088293cfe4393b9eef895741b4fa88d1ee679e7d))
* **lint:** fail on commit-SHA action pins Renovate can't track ([#850](https://github.com/DevSecNinja/.github/issues/850)) ([6ff5fe6](https://github.com/DevSecNinja/.github/commit/6ff5fe677559ca101f8f31917f0a889220004af4))
* **lint:** pass a repository's .trivyignore.yaml to trivy ([#848](https://github.com/DevSecNinja/.github/issues/848)) ([7ee1242](https://github.com/DevSecNinja/.github/commit/7ee124232c654d81e84fb294463493149bba85f6))
* **renovate:** track the devcontainer dotnet feature SDK version ([#846](https://github.com/DevSecNinja/.github/issues/846)) ([d5c85c9](https://github.com/DevSecNinja/.github/commit/d5c85c9fcf72de461ce9c6d218723beef9d45704))


### 🐛 Bug Fixes

* **config-sync:** exclude node_modules in the synced yamlfmt and yamllint configs ([#855](https://github.com/DevSecNinja/.github/issues/855)) ([76dd2ad](https://github.com/DevSecNinja/.github/commit/76dd2ad40956fffacd86995c0b60e7b6269485e7))
* **renovate:** drop the [automerge] title suffix ([#838](https://github.com/DevSecNinja/.github/issues/838)) ([e21a91e](https://github.com/DevSecNinja/.github/commit/e21a91e3cfb9d12a3d07d9093903802a3b206047))

## [6.4.0](https://github.com/DevSecNinja/.github/compare/v6.3.0...v6.4.0) (2026-12-30)


### 🚀 Features

* **config-sync:** arm auto-merge on the config sync PR ([#815](https://github.com/DevSecNinja/.github/issues/815)) ([43cc2c6](https://github.com/DevSecNinja/.github/commit/43cc2c6e93a32105c4fe7057b684222801d38f09))
* **renovate:** show the version change in Renovate PR titles ([#806](https://github.com/DevSecNinja/.github/issues/806)) ([46330aa](https://github.com/DevSecNinja/.github/commit/46330aa882967f66ad286eee0c91db58d6f1c76c))


### 🐛 Bug Fixes

* **config-sync:** look up PRs by head branch, guard cog, fetch from the push URL ([#824](https://github.com/DevSecNinja/.github/issues/824)) ([f194df7](https://github.com/DevSecNinja/.github/commit/f194df777379d81deec1a378e4ccc79e38ce0a08))
* **config-sync:** skip worktree symlinks and scope the pre-push PR lookup ([#822](https://github.com/DevSecNinja/.github/issues/822)) ([9e6978e](https://github.com/DevSecNinja/.github/commit/9e6978ed85eb8cc8dd453759de646468bc0febea))
* **deps:** update node.js to v26 ([#490](https://github.com/DevSecNinja/.github/issues/490)) ([d272b5e](https://github.com/DevSecNinja/.github/commit/d272b5ec3a6ed5115a8bb96ddc84563c5a471b74))
* **github-action:** update action ubuntu to v26 ([#437](https://github.com/DevSecNinja/.github/issues/437)) ([a52400a](https://github.com/DevSecNinja/.github/commit/a52400a395a3fbf9ed2fd498bcc678193457671b))
* **github-tag:** update tag devsecninja/.github to v6 ([#745](https://github.com/DevSecNinja/.github/issues/745)) ([7cb6d55](https://github.com/DevSecNinja/.github/commit/7cb6d55493d0d85aeb0fc91fb18ec75fb3afadc1))
* **github-tag:** update tag jdx/mise-action to v5 ([#415](https://github.com/DevSecNinja/.github/issues/415)) ([eb22d28](https://github.com/DevSecNinja/.github/commit/eb22d2848d0fb11965fa9a9036c1793bacd21e5c))
* **lint:** key the mise tools cache by runner image ([#830](https://github.com/DevSecNinja/.github/issues/830)) ([61ea82a](https://github.com/DevSecNinja/.github/commit/61ea82a2e179a0da163569e2f929e914a53d9771))
* **renovate:** automerge lock file maintenance and the devcontainer image via PR ([#814](https://github.com/DevSecNinja/.github/issues/814)) ([299036f](https://github.com/DevSecNinja/.github/commit/299036f21b3e7a24c5c8ab30b584812c58c482d2))
* **renovate:** group @testing-library/jest-dom majors with Vitest ([#829](https://github.com/DevSecNinja/.github/issues/829)) ([2a41f2e](https://github.com/DevSecNinja/.github/commit/2a41f2e993de2f1e85b5e1a55a0cf3d933117cc5))
* **renovate:** keep Renovate on npm 11 until npm 12 fixes EALLOWREMOTE ([#819](https://github.com/DevSecNinja/.github/issues/819)) ([0491aae](https://github.com/DevSecNinja/.github/commit/0491aae550986c9bcd4543bda4acb7acb49eb2f6))
* **renovate:** pin the APM version Renovate uses to apm-materialize's ([#817](https://github.com/DevSecNinja/.github/issues/817)) ([1c10cbe](https://github.com/DevSecNinja/.github/commit/1c10cbe210f1b868ad611d5786df78980a5e7ce7))
* **renovate:** stop digest lookups for jdx/mise-action version inputs ([#811](https://github.com/DevSecNinja/.github/issues/811)) ([6265731](https://github.com/DevSecNinja/.github/commit/6265731827f4f0652aa6615b2e260d961c988c5b))
* **renovate:** stop digest lookups for setup-node/python/go version inputs ([#827](https://github.com/DevSecNinja/.github/issues/827)) ([3d37b5c](https://github.com/DevSecNinja/.github/commit/3d37b5c915640818d91238c8448f6dbb5d5573f9))

## [6.3.0](https://github.com/DevSecNinja/.github/compare/v6.2.0...v6.3.0) (2026-12-29)


### 🚀 Features

* **renovate:** soak security updates for 5 days ([#804](https://github.com/DevSecNinja/.github/issues/804)) ([69519f6](https://github.com/DevSecNinja/.github/commit/69519f65fb5b645e2a10bfea4051386cb4352b94))

## [6.2.0](https://github.com/DevSecNinja/.github/compare/v6.1.0...v6.2.0) (2026-12-28)


### 🚀 Features

* **ci:** test public repositories on every push to main ([#776](https://github.com/DevSecNinja/.github/issues/776)) ([16e0fee](https://github.com/DevSecNinja/.github/commit/16e0fee6ad1fd20cb38632a39d52ee240225763c))
* **config-sync:** ship the pre-push conflict check script and lefthook command ([#765](https://github.com/DevSecNinja/.github/issues/765)) ([80cc984](https://github.com/DevSecNinja/.github/commit/80cc984c9e55ec68b7ffb9dbd7ef803697f6dd93))
* **config-sync:** sync shared lefthook hooks that each repo extends ([#780](https://github.com/DevSecNinja/.github/issues/780)) ([e782bdf](https://github.com/DevSecNinja/.github/commit/e782bdfda89a15eb74bf7c48ffb9c187794bbf8f))
* **lint:** make the Lint starter workflow visibility-aware ([#798](https://github.com/DevSecNinja/.github/issues/798)) ([234d585](https://github.com/DevSecNinja/.github/commit/234d585303f3ef8ea48af40aad0795457a630bae))
* **renovate:** add a private-repo preset that saves Actions minutes ([#740](https://github.com/DevSecNinja/.github/issues/740)) ([0abbebd](https://github.com/DevSecNinja/.github/commit/0abbebd90d78ac61502398bc5ff5a461d29f851b))
* **renovate:** keep the .mise.toml min_version floor 30 days behind mise releases ([#761](https://github.com/DevSecNinja/.github/issues/761)) ([b51387f](https://github.com/DevSecNinja/.github/commit/b51387fbc8a0e5eef6a93462ca84e6e631e4a4fd))


### 🐛 Bug Fixes

* **ci-failure-issue:** recognize successful workflow reruns ([#741](https://github.com/DevSecNinja/.github/issues/741)) ([7c7d7e1](https://github.com/DevSecNinja/.github/commit/7c7d7e10777a7e23a47778d1c7e14155562aaada))
* **config-sync:** run lefthook-stage-fixed.sh under macOS Bash 3.2 ([#791](https://github.com/DevSecNinja/.github/issues/791)) ([38c6863](https://github.com/DevSecNinja/.github/commit/38c6863cddcb9edf2634f55427f6c28561dd7519))
* **config-sync:** stage formatter fixes safely in the lefthook template ([#770](https://github.com/DevSecNinja/.github/issues/770)) ([412a122](https://github.com/DevSecNinja/.github/commit/412a1224cb9b5126925c3f44a1934d4fe0018b99))
* **deps:** update all non-major dependencies [automerge] ([#771](https://github.com/DevSecNinja/.github/issues/771)) ([3012b10](https://github.com/DevSecNinja/.github/commit/3012b105704c80a66232868a7ddfa2b343540904))
* **github-release:** update release dprint/dprint-plugin-markdown to v0.30.1 [automerge] ([#772](https://github.com/DevSecNinja/.github/issues/772)) ([f796b60](https://github.com/DevSecNinja/.github/commit/f796b607ca41d095c840ed2707383fe48ab5df31))
* **github-release:** update release dprint/dprint-plugin-markdown to v0.31.1 [automerge] ([#799](https://github.com/DevSecNinja/.github/issues/799)) ([d6a7c98](https://github.com/DevSecNinja/.github/commit/d6a7c98380010fa5187b20ed213a5694e12be9a9))
* **github-release:** update release jdx/mise to v2026.12.6 [automerge] ([#800](https://github.com/DevSecNinja/.github/issues/800)) ([3138e81](https://github.com/DevSecNinja/.github/commit/3138e81b4a81872b1a019169c415b6bc307be0f0))
* **links:** exclude hosts that answer 403 to CI runners ([#802](https://github.com/DevSecNinja/.github/issues/802)) ([acae31d](https://github.com/DevSecNinja/.github/commit/acae31d8888f77a8c05261c79ff8584f85f970b1))
* **lint:** pass shellcheck 0.12.0 and shfmt 3.15.0 ([#777](https://github.com/DevSecNinja/.github/issues/777)) ([14792ed](https://github.com/DevSecNinja/.github/commit/14792ed580631170973830227317e78f3aef7892))
* **renovate:** keep the Biome CLI and schema on one release ([#796](https://github.com/DevSecNinja/.github/issues/796)) ([532e36d](https://github.com/DevSecNinja/.github/commit/532e36ddfd7a32e638cc6cdf51504d21b7b15b91))
* **renovate:** keep the jdx/mise version pins out of the weekly batch ([#753](https://github.com/DevSecNinja/.github/issues/753)) ([fb72353](https://github.com/DevSecNinja/.github/commit/fb72353fa54a4e96140bd1515a72951e05ccb19c))


### ⚡ Performance

* **lint:** fold the zizmor gate into all linters and share the mise tool cache ([#734](https://github.com/DevSecNinja/.github/issues/734)) ([965804d](https://github.com/DevSecNinja/.github/commit/965804d6bbf95714cc399d17afac666501d09507))
* **pages:** detect Cloudflare in the validate-inputs job instead of its own ([#738](https://github.com/DevSecNinja/.github/issues/738)) ([fd0239b](https://github.com/DevSecNinja/.github/commit/fd0239b311c63cb22126dd29a9e8cd8096fa37fa))

## [6.1.0](https://github.com/DevSecNinja/.github/compare/v6.0.1...v6.1.0) (2026-12-13)


### 🚀 Features

* **lint:** allow a single PowerShell script call under shell: pwsh ([#749](https://github.com/DevSecNinja/.github/issues/749)) ([2a67910](https://github.com/DevSecNinja/.github/commit/2a67910222f5e3020675eea7fe4b1bcc5eb4a047))
* **lint:** reject line-number ignores in repo zizmor configs ([#747](https://github.com/DevSecNinja/.github/issues/747)) ([2f95218](https://github.com/DevSecNinja/.github/commit/2f95218cf07a3e5fd15f1f8feb34e24180ea9739))


### 🐛 Bug Fixes

* **apm:** materialize with apm 0.38 and fill a missing lock commit from git ls-remote ([#726](https://github.com/DevSecNinja/.github/issues/726)) ([fb16047](https://github.com/DevSecNinja/.github/commit/fb160474e0e9b1a3db038e7698fd9277d8c80958))
* **deps:** update all non-major dependencies [automerge] ([#657](https://github.com/DevSecNinja/.github/issues/657)) ([d75e053](https://github.com/DevSecNinja/.github/commit/d75e053f6e453b0cf8190137ce8a1d4150abd1a1))
* **deps:** update all non-major dependencies [automerge] ([#744](https://github.com/DevSecNinja/.github/issues/744)) ([d67c8a3](https://github.com/DevSecNinja/.github/commit/d67c8a3a02d5afa3a14ac6323b2a34205ea96bfc))

## [6.0.1](https://github.com/DevSecNinja/.github/compare/v6.0.0...v6.0.1) (2026-12-07)


### 🐛 Bug Fixes

* **apm:** keep file modes when materialize redeploys skills ([#722](https://github.com/DevSecNinja/.github/issues/722)) ([2b22cda](https://github.com/DevSecNinja/.github/commit/2b22cdad9e93068ae536859feea42fdd7a2a0bdd))
* **apm:** redeploy locked skills so materialize doesn't delete them ([#717](https://github.com/DevSecNinja/.github/issues/717)) ([b3b198e](https://github.com/DevSecNinja/.github/commit/b3b198ec59654e29b340a11be0edd63b6653a226))

## [6.0.0](https://github.com/DevSecNinja/.github/compare/v5.3.0...v6.0.0) (2026-12-07)


### ⚠ BREAKING CHANGES

* **lint:** block on gitleaks failures whatever lint-fail-on-error says ([#702](https://github.com/DevSecNinja/.github/issues/702))

### 🚀 Features

* **config-sync:** add ruff's flake8-bandit security rules to the ruff template ([#706](https://github.com/DevSecNinja/.github/issues/706)) ([31c718f](https://github.com/DevSecNinja/.github/commit/31c718fdadfedd3a4bdcd103b094e1ca209f609e))
* **lint:** add exclude inputs for yamlfmt, yamllint and dprint ([#715](https://github.com/DevSecNinja/.github/issues/715)) ([9185057](https://github.com/DevSecNinja/.github/commit/9185057d25ed46d26bf3e45046d2793f1113ba1a))
* **lint:** add gitleaks-history-blocking to fail on private history findings ([#704](https://github.com/DevSecNinja/.github/issues/704)) ([ae3b950](https://github.com/DevSecNinja/.github/commit/ae3b9507e81f6847662794c4f5394bdeb6bdc4b0))
* **lint:** block on gitleaks failures whatever lint-fail-on-error says ([#702](https://github.com/DevSecNinja/.github/issues/702)) ([83b805e](https://github.com/DevSecNinja/.github/commit/83b805ee4b4d9c3e3b85a49bd200f53e9e65218e))
* **lint:** run zizmor pedantic and add an opt-in zizmor gate ([#681](https://github.com/DevSecNinja/.github/issues/681)) ([cffb9b4](https://github.com/DevSecNinja/.github/commit/cffb9b4ffcc6ba42572dea62420537253dd7abbf))
* **renovate:** skip the release-age soak for DevSecNinja/.github releases ([#710](https://github.com/DevSecNinja/.github/issues/710)) ([1f2ec8c](https://github.com/DevSecNinja/.github/commit/1f2ec8ce4568e150c5376833ac7316b4e030f149))


### 🐛 Bug Fixes

* **gitleaks:** drop the unexplained global allowlist from the synced config ([#699](https://github.com/DevSecNinja/.github/issues/699)) ([6b1462f](https://github.com/DevSecNinja/.github/commit/6b1462f2978e9a06560cd3c9089342bbeaf5023f))
* **lint:** fail checkov and trivy when they write no SARIF ([#694](https://github.com/DevSecNinja/.github/issues/694)) ([add6407](https://github.com/DevSecNinja/.github/commit/add64075ffce8fc85053aeb2d42d1b3077643616))
* **lint:** fail gitleaks when its config detects nothing ([#693](https://github.com/DevSecNinja/.github/issues/693)) ([1362284](https://github.com/DevSecNinja/.github/commit/13622845798a00e14fe359bb66845e1aff21902d))
* **lint:** read the shared .shellcheckrc with --rcfile ([#692](https://github.com/DevSecNinja/.github/issues/692)) ([72170e4](https://github.com/DevSecNinja/.github/commit/72170e4c7cdfce9b95d2ec3de95623eb6e6a0250))
* **templates:** drop the workflow-level write grant from config-sync ([#700](https://github.com/DevSecNinja/.github/issues/700)) ([8bd2e95](https://github.com/DevSecNinja/.github/commit/8bd2e95dd798e0846c75a3295ec8a278860c16ef))

## [5.3.0](https://github.com/DevSecNinja/.github/compare/v5.2.1...v5.3.0) (2026-12-04)


### 🚀 Features

* **links:** root-dir and exclude-paths inputs, .lycheeignore, release-please excludes ([#675](https://github.com/DevSecNinja/.github/issues/675)) ([c81c8a7](https://github.com/DevSecNinja/.github/commit/c81c8a713e7dcbcd7fc39d20e969e57900e27320))
* **renovate:** group ansible and pipx:ansible updates ([#670](https://github.com/DevSecNinja/.github/issues/670)) ([1bb18c3](https://github.com/DevSecNinja/.github/commit/1bb18c34f90abd3ef04b568ef07ce64715469cf5))


### 🐛 Bug Fixes

* **lint:** upload the gitleaks history once per commit when a Secret scan caller owns it ([#677](https://github.com/DevSecNinja/.github/issues/677)) ([239cee5](https://github.com/DevSecNinja/.github/commit/239cee5f67206025f6a18f7a1987d2f4e2f3b5c1))

## [5.2.1](https://github.com/DevSecNinja/.github/compare/v5.2.0...v5.2.1) (2026-12-02)


### 🐛 Bug Fixes

* **links:** declare the broken-links label and fix the --root-dir example ([#669](https://github.com/DevSecNinja/.github/issues/669)) ([f977aa7](https://github.com/DevSecNinja/.github/commit/f977aa7e91460f4e24641083325406b248c5faf1))
* **links:** pin the caller template to v5.2.0 ([#666](https://github.com/DevSecNinja/.github/issues/666)) ([b7b7f53](https://github.com/DevSecNinja/.github/commit/b7b7f53308d765b76a6d0182098467b9997d6fac))

## [5.2.0](https://github.com/DevSecNinja/.github/compare/v5.1.1...v5.2.0) (2026-12-02)


### 🚀 Features

* **links:** add reusable lychee link-check workflow ([#663](https://github.com/DevSecNinja/.github/issues/663)) ([9cbbfc5](https://github.com/DevSecNinja/.github/commit/9cbbfc5a90788713650e43bc99285bab8a664c5c))

## [5.1.1](https://github.com/DevSecNinja/.github/compare/v5.1.0...v5.1.1) (2026-12-02)


### 🐛 Bug Fixes

* **renovate:** keep APM locks out of lock file maintenance ([#659](https://github.com/DevSecNinja/.github/issues/659)) ([137f185](https://github.com/DevSecNinja/.github/commit/137f1859ba1861d616963107f07e01db46bcdeaf))

## [5.1.0](https://github.com/DevSecNinja/.github/compare/v5.0.1...v5.1.0) (2026-11-27)


### 🚀 Features

* **ci:** add reusable ci-failure-issue workflow ([#652](https://github.com/DevSecNinja/.github/issues/652)) ([914c161](https://github.com/DevSecNinja/.github/commit/914c1610c356c53c67cc0e4606604f6960cae814))
* **lint:** verify attestations of DevSecNinja-built images ([#645](https://github.com/DevSecNinja/.github/issues/645)) ([790468d](https://github.com/DevSecNinja/.github/commit/790468d9697fc3fd331f59e1b401a8f4a8d553ac))


### 🐛 Bug Fixes

* **ci:** grant contents read to the ci-failure-issue caller ([#655](https://github.com/DevSecNinja/.github/issues/655)) ([74b6b4e](https://github.com/DevSecNinja/.github/commit/74b6b4e887309f3523b0602d7f5296198ec340e8))
* **lint:** run the lint caller on push to main so code scanning alerts refresh ([#641](https://github.com/DevSecNinja/.github/issues/641)) ([0604dc0](https://github.com/DevSecNinja/.github/commit/0604dc0b5dc0f8f81837d41faafc91fe51bf7a3e))

## [5.0.1](https://github.com/DevSecNinja/.github/compare/v5.0.0...v5.0.1) (2026-11-24)


### 🐛 Bug Fixes

* **lint:** drop checkov checks skipped with inline comments from SARIF ([#634](https://github.com/DevSecNinja/.github/issues/634)) ([57346b7](https://github.com/DevSecNinja/.github/commit/57346b7d23a0048139729906126c76611f9ff3c6))
* **workflows:** set timeout-minutes on every job ([#640](https://github.com/DevSecNinja/.github/issues/640)) ([c6f0522](https://github.com/DevSecNinja/.github/commit/c6f05225cf9e25a017bcd57a32d67ebcf156df65))

## [5.0.0](https://github.com/DevSecNinja/.github/compare/v4.12.2...v5.0.0) (2026-11-24)


### ⚠ BREAKING CHANGES

* remove the reusable todo-to-issue workflow ([#627](https://github.com/DevSecNinja/.github/issues/627))

### 🚀 Features

* remove the reusable todo-to-issue workflow ([#627](https://github.com/DevSecNinja/.github/issues/627)) ([5a67fcb](https://github.com/DevSecNinja/.github/commit/5a67fcbe37b264b19955df1bbad6624d4f3d3fbd))
* **test-report:** show line coverage from Cobertura or lcov reports ([#630](https://github.com/DevSecNinja/.github/issues/630)) ([a076bd3](https://github.com/DevSecNinja/.github/commit/a076bd336bde1287a6e95db5bd9916e0080468fb))

## [4.12.2](https://github.com/DevSecNinja/.github/compare/v4.12.1...v4.12.2) (2026-11-24)


### 🐛 Bug Fixes

* **renovate:** never hold lock file maintenance on a release-age soak ([#633](https://github.com/DevSecNinja/.github/issues/633)) ([dca178f](https://github.com/DevSecNinja/.github/commit/dca178f8836761b2df2b33ab7b64569e9bcc8ebd))

## [4.12.1](https://github.com/DevSecNinja/.github/compare/v4.12.0...v4.12.1) (2026-11-24)


### 🐛 Bug Fixes

* **lint:** match gitleaks history alerts on gitleaks' own fingerprint ([#625](https://github.com/DevSecNinja/.github/issues/625)) ([edbb2ab](https://github.com/DevSecNinja/.github/commit/edbb2abf7180e25c0521cb0df3575e71710566e5))

## [4.12.0](https://github.com/DevSecNinja/.github/compare/v4.11.0...v4.12.0) (2026-11-24)


### 🚀 Features

* **label-sync:** replace EndBug/label-sync with a gh script ([#620](https://github.com/DevSecNinja/.github/issues/620)) ([15b678a](https://github.com/DevSecNinja/.github/commit/15b678ae909c3aa1eb225e4c38c501c318ec4bf9))


### 🐛 Bug Fixes

* **github-release:** update release dprint/dprint-plugin-markdown to v0.29.0 [automerge] ([#622](https://github.com/DevSecNinja/.github/issues/622)) ([a66256c](https://github.com/DevSecNinja/.github/commit/a66256c5f99fce3744a9a9b1e69c73df833680d1))

## [4.11.0](https://github.com/DevSecNinja/.github/compare/v4.10.1...v4.11.0) (2026-11-23)


### 🚀 Features

* **pages:** add optional test-report-paths input ([#617](https://github.com/DevSecNinja/.github/issues/617)) ([095fe1f](https://github.com/DevSecNinja/.github/commit/095fe1fe680e15cae5ad8a8d74a5a4c3f44b13f7))

## [4.10.1](https://github.com/DevSecNinja/.github/compare/v4.10.0...v4.10.1) (2026-11-23)


### 🐛 Bug Fixes

* **actions:** read root-level testcases and subdirectory paths in test-report ([#614](https://github.com/DevSecNinja/.github/issues/614)) ([44c5a7c](https://github.com/DevSecNinja/.github/commit/44c5a7c9809b5a220b45b774f1706ce0b2bfa89b))

## [4.10.0](https://github.com/DevSecNinja/.github/compare/v4.9.1...v4.10.0) (2026-11-20)


### 🚀 Features

* **actions:** add test-report composite action ([#604](https://github.com/DevSecNinja/.github/issues/604)) ([26872c3](https://github.com/DevSecNinja/.github/commit/26872c34bcb661b3c3dc2c761528834431f94827))

## [4.9.1](https://github.com/DevSecNinja/.github/compare/v4.9.0...v4.9.1) (2026-11-19)


### 🐛 Bug Fixes

* **cooldown:** start the pr-cooldown soak when the current change was first proposed ([#600](https://github.com/DevSecNinja/.github/issues/600)) ([3ed35da](https://github.com/DevSecNinja/.github/commit/3ed35dab6ba61d69345c5ad311bfe2972d114b72))
* **github-tag:** update all non-major dependencies [automerge] ([#489](https://github.com/DevSecNinja/.github/issues/489)) ([642c1d3](https://github.com/DevSecNinja/.github/commit/642c1d3521de47e1d55f20472b51944daab55b30))

## [4.9.0](https://github.com/DevSecNinja/.github/compare/v4.8.0...v4.9.0) (2026-11-18)


### 🚀 Features

* **renovate:** keep open Renovate PRs up to date outside the schedule window ([#594](https://github.com/DevSecNinja/.github/issues/594)) ([9e4b2d9](https://github.com/DevSecNinja/.github/commit/9e4b2d9761b7849223b6fc1ef8bdab1c01e6a84f))
* **renovate:** type dependency commits by what they change, so only runtime and security updates release ([#592](https://github.com/DevSecNinja/.github/issues/592)) ([10e3876](https://github.com/DevSecNinja/.github/commit/10e38762e4b4f803ab57c5781533425dee7dffa9))

## [4.8.0](https://github.com/DevSecNinja/.github/compare/v4.7.0...v4.8.0) (2026-11-18)


### 🚀 Features

* **config-sync:** bootstrap a .gitattributes with LF line endings ([#579](https://github.com/DevSecNinja/.github/issues/579)) ([6a14626](https://github.com/DevSecNinja/.github/commit/6a14626fc42d8aedd34a9b4b9c4ce54199a9e291))
* **lint:** fail on text files committed with CRLF line endings ([#584](https://github.com/DevSecNinja/.github/issues/584)) ([537ed6e](https://github.com/DevSecNinja/.github/commit/537ed6ef933b7058a4b8052e065423d560b4c308))


### 🐛 Bug Fixes

* **config-sync:** drop two optional shellcheck checks from .shellcheckrc ([#586](https://github.com/DevSecNinja/.github/issues/586)) ([76258ab](https://github.com/DevSecNinja/.github/commit/76258ab42c46a6e48a1582b9e85a1ea9de2b3bb2))
* **lint:** disable the zizmor self-repository audit in a shared config ([#591](https://github.com/DevSecNinja/.github/issues/591)) ([04e9b95](https://github.com/DevSecNinja/.github/commit/04e9b9546c104f96084a4b8453b7415029f9449f))

## [4.7.0](https://github.com/DevSecNinja/.github/compare/v4.6.0...v4.7.0) (2026-11-18)


### 🚀 Features

* **lint:** run Biome when the repository has JavaScript, TypeScript, JSON or CSS files ([#563](https://github.com/DevSecNinja/.github/issues/563)) ([bfbfe7b](https://github.com/DevSecNinja/.github/commit/bfbfe7b3a0c221da1817a6deb1c3f63ca71ec942))
* **lint:** run PSScriptAnalyzer when the repository has PowerShell files ([#564](https://github.com/DevSecNinja/.github/issues/564)) ([e5ff289](https://github.com/DevSecNinja/.github/commit/e5ff2896c39209ad6e598b79c181cfdfc14c094f))


### 🐛 Bug Fixes

* **renovate:** use the datasource's default versioning in the shell annotation manager ([#576](https://github.com/DevSecNinja/.github/issues/576)) ([bdae305](https://github.com/DevSecNinja/.github/commit/bdae3053c0657fe0f3dbfc402ee10c75382142c7))

## [4.6.0](https://github.com/DevSecNinja/.github/compare/v4.5.0...v4.6.0) (2026-11-18)


### 🚀 Features

* **lint:** run ruff when the repository has Python files ([#562](https://github.com/DevSecNinja/.github/issues/562)) ([e416a44](https://github.com/DevSecNinja/.github/commit/e416a443e5990d9d1e40b0216271b3c004af5d35))
* **renovate:** enable Renovate's version presets for workflows, biome and Makefiles ([#572](https://github.com/DevSecNinja/.github/issues/572)) ([a8e54fc](https://github.com/DevSecNinja/.github/commit/a8e54fceda871fba41ab1131b0855e3fc3e32ede))
* **renovate:** track shell-script version annotations and CRLF files ([#570](https://github.com/DevSecNinja/.github/issues/570)) ([cc6881e](https://github.com/DevSecNinja/.github/commit/cc6881e75e7122ec9808ae6cdcbf4935a55dafeb))
* **renovate:** update dprint plugin URLs in dprint.json ([#561](https://github.com/DevSecNinja/.github/issues/561)) ([b6c5949](https://github.com/DevSecNinja/.github/commit/b6c5949ac9ff192031b3c876dbba2062142376c5))


### 🐛 Bug Fixes

* **lint:** skip ruff with a warning when the repository doesn't pin it ([#568](https://github.com/DevSecNinja/.github/issues/568)) ([c305c10](https://github.com/DevSecNinja/.github/commit/c305c109d95f94d4585716912c903f7931b9a199))
* **renovate:** extend version presets from customManagers.json5 so they reach the fleet ([#574](https://github.com/DevSecNinja/.github/issues/574)) ([864eadc](https://github.com/DevSecNinja/.github/commit/864eadce3207662039031cadc80a61a63951571b))

## [4.5.0](https://github.com/DevSecNinja/.github/compare/v4.4.1...v4.5.0) (2026-11-17)


### 🚀 Features

* **lint:** report inline scripts in workflow run steps ([#541](https://github.com/DevSecNinja/.github/issues/541)) ([d43123b](https://github.com/DevSecNinja/.github/commit/d43123bc581dfbed887c331f826cd4c5a1faa0c2))

## [4.4.1](https://github.com/DevSecNinja/.github/compare/v4.4.0...v4.4.1) (2026-11-17)


### 🐛 Bug Fixes

* **config-sync:** exclude Python virtualenvs in the synced dprint and yamllint configs ([#556](https://github.com/DevSecNinja/.github/issues/556)) ([c236f60](https://github.com/DevSecNinja/.github/commit/c236f60495d8575c7d70d5511909aa97b950c93c))

## [4.4.0](https://github.com/DevSecNinja/.github/compare/v4.3.0...v4.4.0) (2026-11-17)


### 🚀 Features

* **lint:** add lint-include workflow that runs only the linters a caller enables ([#551](https://github.com/DevSecNinja/.github/issues/551)) ([7b28a65](https://github.com/DevSecNinja/.github/commit/7b28a6528ba86b7cb7f10b084980038e632a79af))

## [4.3.0](https://github.com/DevSecNinja/.github/compare/v4.2.1...v4.3.0) (2026-11-16)


### 🚀 Features

* **renovate:** let pins skip the release-age soak in their own PR ([#547](https://github.com/DevSecNinja/.github/issues/547)) ([2da949c](https://github.com/DevSecNinja/.github/commit/2da949c47cb154d6ff0ab76322fa10407ebc1067))

## [4.2.1](https://github.com/DevSecNinja/.github/compare/v4.2.0...v4.2.1) (2026-11-16)


### 🐛 Bug Fixes

* **lint:** file gitleaks history findings as high-severity security alerts ([#542](https://github.com/DevSecNinja/.github/issues/542)) ([9f5e964](https://github.com/DevSecNinja/.github/commit/9f5e96439bdece1de658b6b6070a39097b82af5f))

## [4.2.0](https://github.com/DevSecNinja/.github/compare/v4.1.0...v4.2.0) (2026-11-16)


### 🚀 Features

* **automation:** sign config-sync and APM PR commits through the API ([#538](https://github.com/DevSecNinja/.github/issues/538)) ([5c662df](https://github.com/DevSecNinja/.github/commit/5c662df18ebba6e696f48defcb579f1541da8167))

## [4.1.0](https://github.com/DevSecNinja/.github/compare/v4.0.0...v4.1.0) (2026-11-16)


### 🚀 Features

* **lint:** scan PR commits on PRs and full history privately ([#525](https://github.com/DevSecNinja/.github/issues/525)) ([795967c](https://github.com/DevSecNinja/.github/commit/795967c245512496b5c20af1aaeb26c246c45383))
* **renovate:** exempt known-stable packages from the abandonment flag ([#531](https://github.com/DevSecNinja/.github/issues/531)) ([36da004](https://github.com/DevSecNinja/.github/commit/36da004359f3362d12c683ebefbd7de93545f75c))
* **renovate:** group Go toolchain updates and add an opt-in go preset ([#533](https://github.com/DevSecNinja/.github/issues/533)) ([95ce390](https://github.com/DevSecNinja/.github/commit/95ce390cb6c80cb57e1992d5b0d88af2a688aa19))
* **renovate:** re-enable digest updates for actions pinned to a branch ([#530](https://github.com/DevSecNinja/.github/issues/530)) ([5b80262](https://github.com/DevSecNinja/.github/commit/5b80262a10a35f9a0469411777f06d7e8cd32354))
* **renovate:** widen the central annotation custom managers ([#534](https://github.com/DevSecNinja/.github/issues/534)) ([8db5057](https://github.com/DevSecNinja/.github/commit/8db5057ccee6d8c790f3998401a89ce41e7fa170))


### 🐛 Bug Fixes

* **config-sync:** make issue-labeler rules valid JavaScript regexes ([#514](https://github.com/DevSecNinja/.github/issues/514)) ([d6986c6](https://github.com/DevSecNinja/.github/commit/d6986c6e485ca73b2140fd6f74d967dff0a93a43))

## [4.0.0](https://github.com/DevSecNinja/.github/compare/v3.7.1...v4.0.0) (2026-11-16)


### ⚠ BREAKING CHANGES

* **renovate:** make renovate.json5 a create-only stub over a central default preset ([#518](https://github.com/DevSecNinja/.github/issues/518))

### 🚀 Features

* **config-sync:** add Python editorconfig section and widen CODEOWNERS requirements glob ([#522](https://github.com/DevSecNinja/.github/issues/522)) ([71b4f97](https://github.com/DevSecNinja/.github/commit/71b4f970437f2b17a3a20dfc5a993f11decee8da))
* **config-sync:** exclude Spec Kit output and virtualenvs in dprint and yamlfmt ([#521](https://github.com/DevSecNinja/.github/issues/521)) ([f19ddb8](https://github.com/DevSecNinja/.github/commit/f19ddb8be1ff665db9bf33a5da89c75973a62819))
* **lint:** annotate redacted gitleaks findings on the PR ([#505](https://github.com/DevSecNinja/.github/issues/505)) ([cabe072](https://github.com/DevSecNinja/.github/commit/cabe0728244f4e543074209f6d25e72fb10f2a71))
* **open-pr:** add a commit-method that GitHub signs ([#517](https://github.com/DevSecNinja/.github/issues/517)) ([61a62d3](https://github.com/DevSecNinja/.github/commit/61a62d33290f69ac656dd431cbc3bf3fa3f58883))
* **renovate:** add opt-in typescript-eslint preset capping TypeScript ([#523](https://github.com/DevSecNinja/.github/issues/523)) ([2748207](https://github.com/DevSecNinja/.github/commit/274820749cb68885cee5e4a939c4c2483273ad75))
* **renovate:** make renovate.json5 a create-only stub over a central default preset ([#518](https://github.com/DevSecNinja/.github/issues/518)) ([611597b](https://github.com/DevSecNinja/.github/commit/611597b1f735e702f34deca8cceef971f3bce02f))
* **renovate:** never pin npm engines ranges ([#519](https://github.com/DevSecNinja/.github/issues/519)) ([0ea9345](https://github.com/DevSecNinja/.github/commit/0ea93452765bcb1a1bf5be83dfe1e57178ae6c86))


### 🐛 Bug Fixes

* **config-sync:** make pr-labeler path rules layout-independent ([#515](https://github.com/DevSecNinja/.github/issues/515)) ([1da86b2](https://github.com/DevSecNinja/.github/commit/1da86b2a4a982688e83733c904474cc1098ab801))

## [3.7.1](https://github.com/DevSecNinja/.github/compare/v3.7.0...v3.7.1) (2026-11-16)


### 🐛 Bug Fixes

* **gitleaks:** extend the default rules in the synced config ([#499](https://github.com/DevSecNinja/.github/issues/499)) ([bdd742f](https://github.com/DevSecNinja/.github/commit/bdd742f38c6a10c7f35f788fc8d8682070aad770))

## [3.7.0](https://github.com/DevSecNinja/.github/compare/v3.6.0...v3.7.0) (2026-11-15)


### 🚀 Features

* **actions:** add ai-commits-badge composite action ([#492](https://github.com/DevSecNinja/.github/issues/492)) ([b7dcf98](https://github.com/DevSecNinja/.github/commit/b7dcf9898c1085901ba9a0dcbb21f824cb5272f7))

## [3.6.0](https://github.com/DevSecNinja/.github/compare/v3.5.0...v3.6.0) (2026-11-12)


### 🚀 Features

* **config-sync:** distribute ai-toolkit instructions to fleet repos ([#486](https://github.com/DevSecNinja/.github/issues/486)) ([f36a042](https://github.com/DevSecNinja/.github/commit/f36a04262bea623da035f9e3d91234a44a4c74cf))


### 🐛 Bug Fixes

* **apm:** install only the org-wide ai-toolkit primitives by subpath ([#485](https://github.com/DevSecNinja/.github/issues/485)) ([8d32c89](https://github.com/DevSecNinja/.github/commit/8d32c89eafaed8774148f5e51918fbd6c08cd61b))
* **open-pr:** create missing labels instead of failing the PR ([#484](https://github.com/DevSecNinja/.github/issues/484)) ([c5e2bcf](https://github.com/DevSecNinja/.github/commit/c5e2bcfc076ea399f9445d73b75a6dac9c307097))
* **renovate:** disable digest pinning for regex github-releases deps ([#479](https://github.com/DevSecNinja/.github/issues/479)) ([01e5d5a](https://github.com/DevSecNinja/.github/commit/01e5d5a5b3a3f834efd98acc19df98b544a5b84b))
* **renovate:** rebase automerge branches when they fall behind ([#477](https://github.com/DevSecNinja/.github/issues/477)) ([c33bf36](https://github.com/DevSecNinja/.github/commit/c33bf36db4adaef0535f5c06f57fed0e684bc2a4))

## [3.5.0](https://github.com/DevSecNinja/.github/compare/v3.4.0...v3.5.0) (2026-11-08)


### 🚀 Features

* **pages:** add build-github-token to build with the read-only token ([#472](https://github.com/DevSecNinja/.github/issues/472)) ([e96393c](https://github.com/DevSecNinja/.github/commit/e96393c992c54a8adae490773c75b977a7aa38be))

## [3.4.0](https://github.com/DevSecNinja/.github/compare/v3.3.0...v3.4.0) (2026-11-08)


### 🚀 Features

* standardize central automation on the DevSecNinja Automation App ([#473](https://github.com/DevSecNinja/.github/issues/473)) ([8882d8a](https://github.com/DevSecNinja/.github/commit/8882d8ad5be1af4a1bf1425621841cd6f0ea4a74))

## [3.3.0](https://github.com/DevSecNinja/.github/compare/v3.2.0...v3.3.0) (2026-11-08)


### 🚀 Features

* **copilot:** add shared explicit model policy ([#452](https://github.com/DevSecNinja/.github/issues/452)) ([3151e96](https://github.com/DevSecNinja/.github/commit/3151e963606d5b95bfe953befa7de6b9971f1de3))
* cut GitHub Actions minutes spent on Renovate-driven CI ([#469](https://github.com/DevSecNinja/.github/issues/469)) ([8e08107](https://github.com/DevSecNinja/.github/commit/8e08107ec83f618a9def82ca1052da16c4b98348))


### 🐛 Bug Fixes

* **agents:** pin security analyzer to Sonnet 5 ([#373](https://github.com/DevSecNinja/.github/issues/373)) ([17de1b1](https://github.com/DevSecNinja/.github/commit/17de1b1672869746f0b038e63ce889738884d3cf))
* **open-pr:** lease pushes against the live branch tip so an existing working branch no longer fails with "stale info" ([8e08107](https://github.com/DevSecNinja/.github/commit/8e08107ec83f618a9def82ca1052da16c4b98348))

## [3.2.0](https://github.com/DevSecNinja/.github/compare/v3.1.0...v3.2.0) (2026-09-05)


### 🚀 Features

* **pages:** add safe Cloudflare DNS cutover ([72727fa](https://github.com/DevSecNinja/.github/commit/72727fa0a01386c335574c0462ad8c3638b476cc))

## [3.1.0](https://github.com/DevSecNinja/.github/compare/v3.0.0...v3.1.0) (2026-09-05)


### 🚀 Features

* **pages:** add custom domain registration ([#342](https://github.com/DevSecNinja/.github/issues/342)) ([1b2ee6f](https://github.com/DevSecNinja/.github/commit/1b2ee6f9e7b6fe6cee51fb67ece92873d29a03df))

## [3.0.0](https://github.com/DevSecNinja/.github/compare/v2.5.0...v3.0.0) (2026-09-04)


### ⚠ BREAKING CHANGES

* **release-please:** require GitHub App authentication ([#335](https://github.com/DevSecNinja/.github/issues/335))

### 🚀 Features

* **release-please:** require GitHub App authentication ([#335](https://github.com/DevSecNinja/.github/issues/335)) ([c278731](https://github.com/DevSecNinja/.github/commit/c278731ad3147892769f9f3c08d0064ea01988ad))


### 🐛 Bug Fixes

* **shell:** apply configured indentation ([#337](https://github.com/DevSecNinja/.github/issues/337)) ([d1012e2](https://github.com/DevSecNinja/.github/commit/d1012e2e80ffc536f131f9d093b98a418011c30a))

## [2.5.0](https://github.com/DevSecNinja/.github/compare/v2.4.0...v2.5.0) (2026-08-18)


### 🚀 Features

* **deps:** update dependency apm-cli ( 0.26.0 ➔ 0.27.0 ) [automerge] ([#321](https://github.com/DevSecNinja/.github/issues/321)) ([d00cc26](https://github.com/DevSecNinja/.github/commit/d00cc263977c0dc0fb9d474d1afc62d61965740e))
* **deps:** update dependency wrangler ( 4.118.0 ➔ 4.119.0 ) [automerge] ([#309](https://github.com/DevSecNinja/.github/issues/309)) ([044b9da](https://github.com/DevSecNinja/.github/commit/044b9da62e169240cc71ae146d38be6efcd7f4e2))
* **deps:** update dependency wrangler ( 4.119.0 ➔ 4.123.0 ) [automerge] ([#318](https://github.com/DevSecNinja/.github/issues/318)) ([d88b8d9](https://github.com/DevSecNinja/.github/commit/d88b8d90f346d2505e654f7a2ea7bb2cd45624bf))
* **github-release:** update release jdx/mise ( v2026.7.14 ➔ v2026.8.0 ) [automerge] ([#319](https://github.com/DevSecNinja/.github/issues/319)) ([70fea47](https://github.com/DevSecNinja/.github/commit/70fea47535c668c0e37a550a7b883f38d729b0df))
* **mise:** update tool uv ( 0.11.32 ➔ 0.12.1 ) [automerge] ([#320](https://github.com/DevSecNinja/.github/issues/320)) ([7db84d1](https://github.com/DevSecNinja/.github/commit/7db84d1ef679952dbed3fdac03fef5288503ec49))
* **renovate:** derive timestamp gating from one matcher ([#312](https://github.com/DevSecNinja/.github/issues/312)) ([be67213](https://github.com/DevSecNinja/.github/commit/be67213109f7b973bc22752c79a5312de6da9597))


### 🐛 Bug Fixes

* **github-release:** update release jdx/mise ( v2026.7.12 ➔ v2026.7.13 ) [automerge] ([#307](https://github.com/DevSecNinja/.github/issues/307)) ([2dcda50](https://github.com/DevSecNinja/.github/commit/2dcda507cd3d617f3d27ab3ba015e4ece2b0aab9))
* **github-release:** update release jdx/mise ( v2026.7.13 ➔ v2026.7.14 ) [automerge] ([#314](https://github.com/DevSecNinja/.github/issues/314)) ([2fb4955](https://github.com/DevSecNinja/.github/commit/2fb4955995c3e6bd84d00a2fb29127a7a6706944))
* **mise:** update tool pipx:checkov ( 3.3.8 ➔ 3.3.9 ) [automerge] ([#317](https://github.com/DevSecNinja/.github/issues/317)) ([42ccc79](https://github.com/DevSecNinja/.github/commit/42ccc798f93f740d6214c8725a6cc150f4da1c43))
* **renovate:** recognize linuxserver version-v* tags ([#310](https://github.com/DevSecNinja/.github/issues/310)) ([d7115e6](https://github.com/DevSecNinja/.github/commit/d7115e64cc3e1ec7f6e67a7b14900c2e8d41be9b))
* **renovate:** scope linuxserver versioning by mirror and tag shape ([#313](https://github.com/DevSecNinja/.github/issues/313)) ([4dc939a](https://github.com/DevSecNinja/.github/commit/4dc939a37df9a50e667d8981480078d53eb593b6))

## [2.4.0](https://github.com/DevSecNinja/.github/compare/v2.3.0...v2.4.0) (2026-08-07)


### Features

* **mise:** update tool zizmor ( 1.27.0 ➔ 1.28.0 ) [automerge] ([#302](https://github.com/DevSecNinja/.github/issues/302)) ([aec0b6a](https://github.com/DevSecNinja/.github/commit/aec0b6a1820c4760c618f4acdccea8a5efd0dc1a))


### Bug Fixes

* **pages:** scope Cloudflare concurrency per project ([#305](https://github.com/DevSecNinja/.github/issues/305)) ([5c5394a](https://github.com/DevSecNinja/.github/commit/5c5394a77432b930c0a534767d7d5818d9521a7e))

## [2.3.0](https://github.com/DevSecNinja/.github/compare/v2.2.0...v2.3.0) (2026-08-07)


### Features

* **deps:** update dependency apm-cli ( 0.24.1 ➔ 0.25.0 ) [automerge] ([#264](https://github.com/DevSecNinja/.github/issues/264)) ([5ee03b1](https://github.com/DevSecNinja/.github/commit/5ee03b18f938ccfb1afd6843081221ee004e99f9))
* **deps:** update dependency apm-cli ( 0.25.0 ➔ 0.26.0 ) [automerge] ([#274](https://github.com/DevSecNinja/.github/issues/274)) ([dca6f71](https://github.com/DevSecNinja/.github/commit/dca6f7114e52d99b308ebdfb6ee1284c19c744d4))
* **deps:** update dependency wrangler ( 4.107.1 ➔ 4.110.0 ) [automerge] ([#265](https://github.com/DevSecNinja/.github/issues/265)) ([c17a963](https://github.com/DevSecNinja/.github/commit/c17a963931367d6c9b0993d171dac363bee5f582))
* **deps:** update dependency wrangler ( 4.110.0 ➔ 4.111.0 ) [automerge] ([#273](https://github.com/DevSecNinja/.github/issues/273)) ([0396f6e](https://github.com/DevSecNinja/.github/commit/0396f6ec97fe3fb4b7578e21d4fdf915fb3db1ca))
* **deps:** update dependency wrangler ( 4.111.0 ➔ 4.113.0 ) [automerge] ([#282](https://github.com/DevSecNinja/.github/issues/282)) ([fbc501b](https://github.com/DevSecNinja/.github/commit/fbc501b66f651dd896cc2b46ea4fdb4c2ff309f4))
* **deps:** update dependency wrangler ( 4.113.0 ➔ 4.114.0 ) [automerge] ([#283](https://github.com/DevSecNinja/.github/issues/283)) ([1a236b2](https://github.com/DevSecNinja/.github/commit/1a236b2ab2d5070e06ada4e7a4a76e0dc6c48afd))
* **deps:** update dependency wrangler ( 4.114.0 ➔ 4.115.0 ) [automerge] ([#296](https://github.com/DevSecNinja/.github/issues/296)) ([77f2284](https://github.com/DevSecNinja/.github/commit/77f2284942371e3f1030fdf563a1605b40882225))
* **deps:** update dependency wrangler ( 4.115.0 ➔ 4.116.0 ) [automerge] ([#297](https://github.com/DevSecNinja/.github/issues/297)) ([accf876](https://github.com/DevSecNinja/.github/commit/accf876d6cdd85dede6d1f791ff87675914fd62b))
* **deps:** update dependency wrangler ( 4.116.0 ➔ 4.118.0 ) [automerge] ([#301](https://github.com/DevSecNinja/.github/issues/301)) ([b953424](https://github.com/DevSecNinja/.github/commit/b953424e09e534de9394b2e3abd2f2a4e983463f))
* **github-release:** update release jdx/mise ( v2026.6.14 ➔ v2026.7.0 ) [automerge] ([#271](https://github.com/DevSecNinja/.github/issues/271)) ([c558dca](https://github.com/DevSecNinja/.github/commit/c558dcaa22964ec99051c32f655543916b305545))
* **mise:** update tool dprint ( 0.54.0 ➔ 0.55.0 ) [automerge] ([#262](https://github.com/DevSecNinja/.github/issues/262)) ([7aeefdf](https://github.com/DevSecNinja/.github/commit/7aeefdf92526c37e76b9d3add3bb126c9e171dd1))
* **mise:** update tool trivy ( 0.71.2 ➔ 0.72.0 ) [automerge] ([#272](https://github.com/DevSecNinja/.github/issues/272)) ([46d7b4f](https://github.com/DevSecNinja/.github/commit/46d7b4f3e9a550ee5f88c245817a55065331ebe1))
* **mise:** update tool zizmor ( 1.26.1 ➔ 1.27.0 ) [automerge] ([#292](https://github.com/DevSecNinja/.github/issues/292)) ([d82cecd](https://github.com/DevSecNinja/.github/commit/d82cecd90abb19272438d9b9cd5ec14c5fb18754))
* **pages:** add optional go-version input ([#298](https://github.com/DevSecNinja/.github/issues/298)) ([53ed8b3](https://github.com/DevSecNinja/.github/commit/53ed8b358bfa9a518c14e87e4a6c8b046c6f81f0))
* **pages:** deploy prebuilt artifacts via artifact-name ([#304](https://github.com/DevSecNinja/.github/issues/304)) ([0a2b9f0](https://github.com/DevSecNinja/.github/commit/0a2b9f0a231c8319d3c53a82071a58d767b99046))
* **renovate:** PR-age cooldown for registries without trusted timestamps ([#286](https://github.com/DevSecNinja/.github/issues/286)) ([1465118](https://github.com/DevSecNinja/.github/commit/14651183caf76526c7596e60fce70437f6ad1831))


### Bug Fixes

* **deps:** update dependency apm-cli ( 0.24.0 ➔ 0.24.1 ) [automerge] ([#259](https://github.com/DevSecNinja/.github/issues/259)) ([9f63c58](https://github.com/DevSecNinja/.github/commit/9f63c58c32375fd8f49e3a6da101f622cd13706c))
* **deps:** update dependency wrangler ( 4.107.0 ➔ 4.107.1 ) [automerge] ([#260](https://github.com/DevSecNinja/.github/issues/260)) ([96f8a37](https://github.com/DevSecNinja/.github/commit/96f8a37b5e1c9a75c6cb7d340bf8ddf14101e62f))
* **github-release:** update release jdx/mise ( v2026.6.11 ➔ v2026.6.14 ) [automerge] ([#251](https://github.com/DevSecNinja/.github/issues/251)) ([ee62ce3](https://github.com/DevSecNinja/.github/commit/ee62ce394d04fe899de11baa1a13b8fe680da010))
* **github-release:** update release jdx/mise ( v2026.7.0 ➔ v2026.7.5 ) [automerge] ([#277](https://github.com/DevSecNinja/.github/issues/277)) ([b41a91b](https://github.com/DevSecNinja/.github/commit/b41a91b896fec163d117b7c2fdee70b996a20d22))
* **github-release:** update release jdx/mise ( v2026.7.5 ➔ v2026.7.7 ) [automerge] ([#289](https://github.com/DevSecNinja/.github/issues/289)) ([045fd61](https://github.com/DevSecNinja/.github/commit/045fd610864d0a5f669b24ac50316f95834b5246))
* **github-release:** update release jdx/mise ( v2026.7.7 ➔ v2026.7.12 ) [automerge] ([#299](https://github.com/DevSecNinja/.github/issues/299)) ([920fcc6](https://github.com/DevSecNinja/.github/commit/920fcc64393f0617ac37bf7d44edd16a991b8ac2))
* **mise:** update tool dprint ( 0.55.0 ➔ 0.55.1 ) [automerge] ([#263](https://github.com/DevSecNinja/.github/issues/263)) ([de4fa66](https://github.com/DevSecNinja/.github/commit/de4fa663aef51dd1ab3adc01a9e5658ba08dd24f))
* **mise:** update tool dprint ( 0.55.1 ➔ 0.55.2 ) [automerge] ([#290](https://github.com/DevSecNinja/.github/issues/290)) ([5f0ca1a](https://github.com/DevSecNinja/.github/commit/5f0ca1a6169d0f711e827d1d049ada5ab66777f7))
* **mise:** update tool lefthook ( 2.1.9 ➔ 2.1.10 ) [automerge] ([#278](https://github.com/DevSecNinja/.github/issues/278)) ([889aaba](https://github.com/DevSecNinja/.github/commit/889aaba3f77cce884db0f609c63a51af9714c284))
* **mise:** update tool pipx:checkov ( 3.3.1 ➔ 3.3.2 ) [automerge] ([#252](https://github.com/DevSecNinja/.github/issues/252)) ([276dd10](https://github.com/DevSecNinja/.github/commit/276dd10e72db8bd2f544e6aefd2b9bf8beb6925c))
* **mise:** update tool pipx:checkov ( 3.3.2 ➔ 3.3.6 ) [automerge] ([#268](https://github.com/DevSecNinja/.github/issues/268)) ([38f0253](https://github.com/DevSecNinja/.github/commit/38f02539b12f5240dd165eb6822a93c58498ff7c))
* **mise:** update tool pipx:checkov ( 3.3.6 ➔ 3.3.8 ) [automerge] ([#279](https://github.com/DevSecNinja/.github/issues/279)) ([17cd014](https://github.com/DevSecNinja/.github/commit/17cd014a75772cc3c3e1df5035f9b156f690095f))
* **mise:** update tool uv ( 0.11.23 ➔ 0.11.24 ) [automerge] ([#253](https://github.com/DevSecNinja/.github/issues/253)) ([0d40409](https://github.com/DevSecNinja/.github/commit/0d40409106c2a2b5ae1a5167cc057bb9c15fff66))
* **mise:** update tool uv ( 0.11.24 ➔ 0.11.25 ) [automerge] ([#261](https://github.com/DevSecNinja/.github/issues/261)) ([ee9e92b](https://github.com/DevSecNinja/.github/commit/ee9e92bb172b6d853b2404df5bef4cce9b6960aa))
* **mise:** update tool uv ( 0.11.25 ➔ 0.11.26 ) [automerge] ([#269](https://github.com/DevSecNinja/.github/issues/269)) ([cd723be](https://github.com/DevSecNinja/.github/commit/cd723be11f04e96b461c509c7fe395021e2d85f0))
* **mise:** update tool uv ( 0.11.26 ➔ 0.11.28 ) [automerge] ([#280](https://github.com/DevSecNinja/.github/issues/280)) ([15d7e11](https://github.com/DevSecNinja/.github/commit/15d7e1169693e9b496ec8d4278ef0fb865a7504a))
* **mise:** update tool uv ( 0.11.28 ➔ 0.11.29 ) [automerge] ([#291](https://github.com/DevSecNinja/.github/issues/291)) ([2df23c1](https://github.com/DevSecNinja/.github/commit/2df23c1b038cda83fe2088ff8278d75d69193c07))
* **mise:** update tool uv ( 0.11.29 ➔ 0.11.32 ) [automerge] ([#300](https://github.com/DevSecNinja/.github/issues/300)) ([1d48a4e](https://github.com/DevSecNinja/.github/commit/1d48a4ef54f190a5a6a3e17795f0da49ce2fe19b))
* **renovate:** drop invalid minimumReleaseAge override on automerge rule ([#285](https://github.com/DevSecNinja/.github/issues/285)) ([37b3eb0](https://github.com/DevSecNinja/.github/commit/37b3eb0f42e407d1200c8a52f3500e0578fc9e40))
* **renovate:** set internalChecksFilter to strict ([#284](https://github.com/DevSecNinja/.github/issues/284)) ([46c8d52](https://github.com/DevSecNinja/.github/commit/46c8d52b2f3ca613956756a583332ba84b7f938e))
* **renovate:** stop behind-base rebases resetting the pr-cooldown clock ([#287](https://github.com/DevSecNinja/.github/issues/287)) ([53f8930](https://github.com/DevSecNinja/.github/commit/53f89301b4b90aab188a8751731b5d8f7e0c8255))

## [2.2.0](https://github.com/DevSecNinja/.github/compare/v2.1.0...v2.2.0) (2026-07-07)


### Features

* **deps:** update dependency apm-cli ( 0.23.1 ➔ 0.24.0 ) [automerge] ([#247](https://github.com/DevSecNinja/.github/issues/247)) ([dcb8c94](https://github.com/DevSecNinja/.github/commit/dcb8c946f16162040d40fd25554f21be6666b62f))
* **deps:** update dependency wrangler ( 4.105.0 ➔ 4.106.0 ) [automerge] ([#241](https://github.com/DevSecNinja/.github/issues/241)) ([8b65ff6](https://github.com/DevSecNinja/.github/commit/8b65ff6f25b16c20e322de017fb7a9d9b43fd78f))
* **deps:** update dependency wrangler ( 4.106.0 ➔ 4.107.0 ) [automerge] ([#248](https://github.com/DevSecNinja/.github/issues/248)) ([13630dd](https://github.com/DevSecNinja/.github/commit/13630dd537ab88cb15ffe4472b36f4ca055a1ec0))
* **github-tag:** update tag devsecninja/ai-toolkit ( v0.7.0 ➔ v0.8.0 ) [automerge] ([#245](https://github.com/DevSecNinja/.github/issues/245)) ([0eb545a](https://github.com/DevSecNinja/.github/commit/0eb545afa3246c9600f64df3c55edc5b59e9296d))
* **lint:** add upload-sarif input to skip GitHub code scanning upload ([#249](https://github.com/DevSecNinja/.github/issues/249)) ([30660c7](https://github.com/DevSecNinja/.github/commit/30660c73201c5ad1ffd96b9b447bf60c5fd88ac1))
* **mise:** update tool pipx:json5 ( 0.14.0 ➔ 0.15.0 ) [automerge] ([#244](https://github.com/DevSecNinja/.github/issues/244)) ([d2cdf62](https://github.com/DevSecNinja/.github/commit/d2cdf620c62b979562ed4eb35a78fbb09de754fe))
* **mise:** update tool zizmor ( 1.25.2 ➔ 1.26.1 ) [automerge] ([#246](https://github.com/DevSecNinja/.github/issues/246)) ([31bcb5f](https://github.com/DevSecNinja/.github/commit/31bcb5f5a35440948762946a1f2b6b81843b34d3))


### Bug Fixes

* **mise:** update tool uv ( 0.11.22 ➔ 0.11.23 ) [automerge] ([#242](https://github.com/DevSecNinja/.github/issues/242)) ([21344d2](https://github.com/DevSecNinja/.github/commit/21344d271e67aedb93fae6fb291032da1faf4fe8))

## [2.1.0](https://github.com/DevSecNinja/.github/compare/v2.0.0...v2.1.0) (2026-07-03)


### Features

* **deps:** update dependency apm-cli ( 0.21.0 ➔ 0.22.0 ) [automerge] ([#214](https://github.com/DevSecNinja/.github/issues/214)) ([a9c7e67](https://github.com/DevSecNinja/.github/commit/a9c7e6701d1da32a05c9718d1a4a1610bb1a70b5))
* **deps:** update dependency apm-cli ( 0.22.0 ➔ 0.23.1 ) [automerge] ([#236](https://github.com/DevSecNinja/.github/issues/236)) ([1c2c307](https://github.com/DevSecNinja/.github/commit/1c2c307bf27ea3df1700f080d564aec9f8f124d1))
* **deps:** update dependency wrangler ( 4.102.0 ➔ 4.105.0 ) [automerge] ([#213](https://github.com/DevSecNinja/.github/issues/213)) ([0ea0bbe](https://github.com/DevSecNinja/.github/commit/0ea0bbe63654e04dedd544b2803578d255da85bb))
* **github-tag:** update tag devsecninja/ai-toolkit ( v0.3.0 ➔ v0.6.2 ) [automerge] ([#215](https://github.com/DevSecNinja/.github/issues/215)) ([2cac081](https://github.com/DevSecNinja/.github/commit/2cac08183aa57fefc1a0a687e1a4a8b8916ee481))
* **github-tag:** update tag devsecninja/ai-toolkit ( v0.6.2 ➔ v0.7.0 ) [automerge] ([#237](https://github.com/DevSecNinja/.github/issues/237)) ([46e0c28](https://github.com/DevSecNinja/.github/commit/46e0c28e0e04c23c1985fb0064a88d6a677d6263))
* **mise:** update tool pipx:checkov ( 3.2.533 ➔ 3.3.1 ) [automerge] ([#217](https://github.com/DevSecNinja/.github/issues/217)) ([7bbbe00](https://github.com/DevSecNinja/.github/commit/7bbbe00c8e86fa69123d4947e25a96d641cb06f9))
* **sync:** distribute and consume labels-base.yaml via config-sync ([#223](https://github.com/DevSecNinja/.github/issues/223)) ([f219d42](https://github.com/DevSecNinja/.github/commit/f219d4217f2055f44506306bfc397b18f0c3ade0))


### Bug Fixes

* **ci:** config-sync only fails when pipeline fails, not when changes detected ([#225](https://github.com/DevSecNinja/.github/issues/225)) ([1b46a68](https://github.com/DevSecNinja/.github/commit/1b46a688747352ecd4851336a58da307b23066b0))
* fetch materialize branch in workflow ([de33b8c](https://github.com/DevSecNinja/.github/commit/de33b8cad9375ebeb34e57b2b4d283ee049764f6))
* **github-release:** update release jdx/mise ( v2026.6.1 ➔ v2026.6.3 ) [automerge] ([#210](https://github.com/DevSecNinja/.github/issues/210)) ([88053b4](https://github.com/DevSecNinja/.github/commit/88053b4c46435fc5e758103910dcaf08d762f989))
* **github-release:** update release jdx/mise ( v2026.6.3 ➔ v2026.6.4 ) [automerge] ([#218](https://github.com/DevSecNinja/.github/issues/218)) ([c91478b](https://github.com/DevSecNinja/.github/commit/c91478b32676e1b347e96afe319cda88078f4662))
* **github-release:** update release jdx/mise ( v2026.6.4 ➔ v2026.6.5 ) [automerge] ([#219](https://github.com/DevSecNinja/.github/issues/219)) ([f3539ca](https://github.com/DevSecNinja/.github/commit/f3539ca7107cb66c051e8c31905ec003e62364fb))
* **github-release:** update release jdx/mise ( v2026.6.5 ➔ v2026.6.6 ) [automerge] ([#220](https://github.com/DevSecNinja/.github/issues/220)) ([65b20fe](https://github.com/DevSecNinja/.github/commit/65b20feed043bc2c4bff07845b8e57fe7240aa9b))
* **github-release:** update release jdx/mise ( v2026.6.6 ➔ v2026.6.9 ) [automerge] ([#221](https://github.com/DevSecNinja/.github/issues/221)) ([df6f420](https://github.com/DevSecNinja/.github/commit/df6f420c7987f86f2593b24cdef521925b97c9a5))
* **github-release:** update release jdx/mise ( v2026.6.9 ➔ v2026.6.11 ) [automerge] ([#232](https://github.com/DevSecNinja/.github/issues/232)) ([63e120b](https://github.com/DevSecNinja/.github/commit/63e120b29c51906836558fcb953a5bff2ebbda9b))
* **lint:** install caller-pinned mise tools; friendly error when a tool isn't pinned ([#239](https://github.com/DevSecNinja/.github/issues/239)) ([56235e1](https://github.com/DevSecNinja/.github/commit/56235e16683e74b5a826c4656be6953dd798d4a4))
* **mise:** update tool trivy ( 0.71.0 ➔ 0.71.2 ) [automerge] ([#233](https://github.com/DevSecNinja/.github/issues/233)) ([2636596](https://github.com/DevSecNinja/.github/commit/2636596da4b010c75caa39c5f82a87228a209994))
* **mise:** update tool uv ( 0.11.21 ➔ 0.11.22 ) [automerge] ([#234](https://github.com/DevSecNinja/.github/issues/234)) ([f5fb5c7](https://github.com/DevSecNinja/.github/commit/f5fb5c752e5bc82b03fef619c57152c37afdd869))

## [2.0.0](https://github.com/DevSecNinja/.github/compare/v1.9.0...v2.0.0) (2026-06-23)


### ⚠ BREAKING CHANGES

* **pages:** require artifact-path input ([#207](https://github.com/DevSecNinja/.github/issues/207))

### Features

* **pages:** require artifact-path input ([#207](https://github.com/DevSecNinja/.github/issues/207)) ([6197650](https://github.com/DevSecNinja/.github/commit/6197650cb86e334c7fbd1f8c49239474a4449ec7))

## [1.9.0](https://github.com/DevSecNinja/.github/compare/v1.8.0...v1.9.0) (2026-06-23)


### Features

* **apm:** activate apm-sync on the .github consumer ([#195](https://github.com/DevSecNinja/.github/issues/195)) ([ec157a4](https://github.com/DevSecNinja/.github/commit/ec157a4b34198865e139caa58a9552ed645e5400))
* **deps:** update dependency wrangler ( 4.101.0 ➔ 4.102.0 ) [automerge] ([#203](https://github.com/DevSecNinja/.github/issues/203)) ([d00a875](https://github.com/DevSecNinja/.github/commit/d00a8753dda4d80dece76e47b96009df9e2378a7))
* **github-release:** update mise ( v2026.5.16 ➔ v2026.6.1 ) [automerge] ([#187](https://github.com/DevSecNinja/.github/issues/187)) ([0486962](https://github.com/DevSecNinja/.github/commit/04869625dbbbed485ecee01622c196140162faa7))
* **labels:** add apm-sync base label for materialize PRs ([#205](https://github.com/DevSecNinja/.github/issues/205)) ([13bbc73](https://github.com/DevSecNinja/.github/commit/13bbc73faf011796addeeceaa4d73281c8b0f399))
* **mise:** update tool trivy ( 0.70.0 ➔ 0.71.0 ) [automerge] ([#189](https://github.com/DevSecNinja/.github/issues/189)) ([38532b6](https://github.com/DevSecNinja/.github/commit/38532b6ef72ab400109bfd1359b10880bd4a3309))
* **pages:** add Cloudflare acceptance deploy and release-gated production ([#181](https://github.com/DevSecNinja/.github/issues/181)) ([da8af05](https://github.com/DevSecNinja/.github/commit/da8af05e48d6940336264dd025a3fb2811c57384))
* **pages:** make node-version and wrangler-version optional ([#206](https://github.com/DevSecNinja/.github/issues/206)) ([3fdcae5](https://github.com/DevSecNinja/.github/commit/3fdcae5460d36c23f1f21e604cb16b0cc2220838))


### Bug Fixes

* **apm:** maintain ai-toolkit pin via Renovate + materialize workflow ([#199](https://github.com/DevSecNinja/.github/issues/199)) ([5f9bb48](https://github.com/DevSecNinja/.github/commit/5f9bb48c8f05d5acf2a76ee4caedb2f22da388b7))
* **apm:** materialize post-merge in a separate PR, not on the Renovate branch ([#202](https://github.com/DevSecNinja/.github/issues/202)) ([fbc6913](https://github.com/DevSecNinja/.github/commit/fbc6913410b11a28741d6621f6ccd5545853a21e))
* **ci:** resolve zizmor template-injection, artipacked, and cache-poisoning alerts ([#204](https://github.com/DevSecNinja/.github/issues/204)) ([8a5b1ee](https://github.com/DevSecNinja/.github/commit/8a5b1ee8d2617a58b4ada10217da9833204f3b8c))

## [1.8.0](https://github.com/DevSecNinja/.github/compare/v1.7.0...v1.8.0) (2026-06-21)


### Features

* **apm:** add reusable APM sync workflow + onboarding ([#194](https://github.com/DevSecNinja/.github/issues/194)) ([2fe813b](https://github.com/DevSecNinja/.github/commit/2fe813bc202e7626225aa998b65ecc115d1f0c1f))
* **apm:** onboard repositority into my apm ([6d2632d](https://github.com/DevSecNinja/.github/commit/6d2632dade381193582cd23e4465c8572e86577b))
* **deps:** update dependency wrangler ( 4.100.0 ➔ 4.101.0 ) [automerge] ([#190](https://github.com/DevSecNinja/.github/issues/190)) ([3c349e9](https://github.com/DevSecNinja/.github/commit/3c349e94af35436e9f15cd8d79aacb01a43cd90b))


### Bug Fixes

* **mise:** update tool pipx:checkov ( 3.2.530 ➔ 3.2.533 ) [automerge] ([#182](https://github.com/DevSecNinja/.github/issues/182)) ([c588e8b](https://github.com/DevSecNinja/.github/commit/c588e8b8569b741ce33837d2ea1312721c046bce))
* **pages:** stamp real head commit on PR preview builds ([#185](https://github.com/DevSecNinja/.github/issues/185)) ([d88fa46](https://github.com/DevSecNinja/.github/commit/d88fa46e77859f6e89dba504fdecf1217463d0e6))

## [1.7.0](https://github.com/DevSecNinja/.github/compare/v1.6.1...v1.7.0) (2026-06-18)


### Features

* **deps:** update dependency wrangler ( 4.95.0 ➔ 4.97.0 ) [automerge] ([#158](https://github.com/DevSecNinja/.github/issues/158)) ([3d14dd6](https://github.com/DevSecNinja/.github/commit/3d14dd698e29b57dd7a0623cea6aae6433d86acc))
* **deps:** update dependency wrangler ( 4.97.0 ➔ 4.98.0 ) [automerge] ([#162](https://github.com/DevSecNinja/.github/issues/162)) ([c04ee2c](https://github.com/DevSecNinja/.github/commit/c04ee2c1334c6a9846ad87b6f82c56772fd7ca0a))
* **deps:** update dependency wrangler ( 4.98.0 ➔ 4.100.0 ) [automerge] ([#174](https://github.com/DevSecNinja/.github/issues/174)) ([416eecb](https://github.com/DevSecNinja/.github/commit/416eecb2672f49bda501bab70cb18ba8da8cb81b))
* **renovate:** add digest-pinned container image custom manager ([#172](https://github.com/DevSecNinja/.github/issues/172)) ([aa43930](https://github.com/DevSecNinja/.github/commit/aa43930230d408f1a80393414001cff8a6d8466e))
* **renovate:** branch-automerge dotfiles devcontainer digest updates without tests ([#161](https://github.com/DevSecNinja/.github/issues/161)) ([5657813](https://github.com/DevSecNinja/.github/commit/56578137cb1f20e832f041a07866d7e76543f175))
* **renovate:** merge dotfiles devcontainer digests anytime and fix dprint failure ([#164](https://github.com/DevSecNinja/.github/issues/164)) ([a0618e2](https://github.com/DevSecNinja/.github/commit/a0618e21b2f3373f69168c9fa9a0fe382e1f2935))


### Bug Fixes

* **github-release:** update mise ( v2026.5.11 ➔ v2026.5.14 ) [automerge] ([#153](https://github.com/DevSecNinja/.github/issues/153)) ([56550d3](https://github.com/DevSecNinja/.github/commit/56550d3af0675aba1747f4f47c42885b7d7ff0c4))
* **github-release:** update mise ( v2026.5.14 ➔ v2026.5.15 ) [automerge] ([#159](https://github.com/DevSecNinja/.github/issues/159)) ([334758a](https://github.com/DevSecNinja/.github/commit/334758a71a71c9fcfbc7cfcf6a643dc07d454add))
* **github-release:** update mise ( v2026.5.15 ➔ v2026.5.16 ) [automerge] ([#167](https://github.com/DevSecNinja/.github/issues/167)) ([7b793ad](https://github.com/DevSecNinja/.github/commit/7b793ada5b7348ca90447006d6f4493325ace6fa))
* make go-lint version optional since we don't always lint go ([61a23c2](https://github.com/DevSecNinja/.github/commit/61a23c2b98ecf387ecd2828d26a5be89f8c39105))
* **mise:** update tool lefthook ( 2.1.6 ➔ 2.1.8 ) [automerge] ([#154](https://github.com/DevSecNinja/.github/issues/154)) ([947b145](https://github.com/DevSecNinja/.github/commit/947b1456f750b625eac6d9f1bb8e848c9e83460b))
* **mise:** update tool lefthook ( 2.1.8 ➔ 2.1.9 ) [automerge] ([#169](https://github.com/DevSecNinja/.github/issues/169)) ([566ce48](https://github.com/DevSecNinja/.github/commit/566ce4867ae945b215900dc72620bca8ac4acc02))
* **mise:** update tool pipx:checkov ( 3.2.529 ➔ 3.2.530 ) [automerge] ([#168](https://github.com/DevSecNinja/.github/issues/168)) ([11841c5](https://github.com/DevSecNinja/.github/commit/11841c5bf7d1563748c0b0226a663cda5baba18c))
* prevent shellcheck/shfmt failure when no shell scripts exist ([42655d5](https://github.com/DevSecNinja/.github/commit/42655d55283d693b9e7242cdf501ac0d7a063162))
* **renovate:** add minimumReleaseAge 0 to autoMerge configuration ([40ac871](https://github.com/DevSecNinja/.github/commit/40ac87193708e50cec2ca48595c763378c31600c))
* **renovate:** expand CODEOWNERS bot-bump exceptions to cover manifests ([df89220](https://github.com/DevSecNinja/.github/commit/df89220437aa52c20d5239583e509b9c01a80b65))
* **renovate:** strip leading v from mise node version pins ([#176](https://github.com/DevSecNinja/.github/issues/176)) ([ec1a62a](https://github.com/DevSecNinja/.github/commit/ec1a62a44dde7dfb5e057b759f2618ef72a44e6f))
* temp update base.json5 to allow unsafe executions ([652fcb3](https://github.com/DevSecNinja/.github/commit/652fcb33d2cb45cc85ce6165bca4b1ba23d49f52))

## [1.6.1](https://github.com/DevSecNinja/.github/compare/v1.6.0...v1.6.1) (2026-06-01)


### Bug Fixes

* **workflows:** restore persisted creds on caller checkout for open-pr ([#147](https://github.com/DevSecNinja/.github/issues/147)) ([2ffca5f](https://github.com/DevSecNinja/.github/commit/2ffca5f2e99b94982c70da6571e3a1983e6d1b74))

## [1.6.0](https://github.com/DevSecNinja/.github/compare/v1.5.0...v1.6.0) (2026-06-01)


### Features

* config sync nested codeowners ([#146](https://github.com/DevSecNinja/.github/issues/146)) ([f296be4](https://github.com/DevSecNinja/.github/commit/f296be4831868e121232ef3f381d3daf4874ad14))
* **config-sync:** support nested paths and centrally manage CODEOWNERS ([#144](https://github.com/DevSecNinja/.github/issues/144)) ([4683261](https://github.com/DevSecNinja/.github/commit/46832610404ed21c70c2f06485306645e7d1fd3a))

## [1.5.0](https://github.com/DevSecNinja/.github/compare/v1.4.0...v1.5.0) (2026-06-01)


### Features

* **deps:** Update dependency wrangler ( 3.114.17 ➔ 4.92.0 ) ([#132](https://github.com/DevSecNinja/.github/issues/132)) ([459b7b5](https://github.com/DevSecNinja/.github/commit/459b7b58f6e714e2f8185f953a5647d7ffa4fd87))
* **deps:** update dependency wrangler ( 4.92.0 ➔ 4.95.0 ) ([#135](https://github.com/DevSecNinja/.github/issues/135)) ([92f7b7a](https://github.com/DevSecNinja/.github/commit/92f7b7af0152f2955b691d4fa029f5fadb8653e0))
* **mise:** update tool zizmor ( 1.24.1 ➔ 1.25.0 ) ([#122](https://github.com/DevSecNinja/.github/issues/122)) ([89b97e8](https://github.com/DevSecNinja/.github/commit/89b97e84b03ce33d64faec616fd322849ac5e176))
* **pages:** support Cloudflare production deploys ([a8f6fb5](https://github.com/DevSecNinja/.github/commit/a8f6fb55948a23ca75c427a46dc00787b4bd5d70))
* **renovate:** append `[automerge]` suffix to auto-merge PR titles ([#129](https://github.com/DevSecNinja/.github/issues/129)) ([c23a538](https://github.com/DevSecNinja/.github/commit/c23a53868e6bbfb2c703cc9bb719b48f11aa7370))
* **renovate:** auto-merge non-major updates after soak and enforce custom-manager governance ([20c696b](https://github.com/DevSecNinja/.github/commit/20c696bbe62ff134635269fdeda5594ae10542af))
* **renovate:** prevent lockfile refreshes not working due to minimum release age ([70e9026](https://github.com/DevSecNinja/.github/commit/70e9026ae9d819cd6bc140f7d09c58b2900135fe))


### Bug Fixes

* **ci:** disable setup-node caching by default in Pages workflow ([#139](https://github.com/DevSecNinja/.github/issues/139)) ([40674e1](https://github.com/DevSecNinja/.github/commit/40674e1dbee4b6ec84d060830ef41d7f188bb36d))
* **ci:** scope release-please App token to least privilege ([#137](https://github.com/DevSecNinja/.github/issues/137)) ([f992e18](https://github.com/DevSecNinja/.github/commit/f992e18e529ba67c268ffd64579484a4b56126e4))
* **github-release:** update release golangci/golangci-lint ( v2.12.1 ➔ v2.12.2 ) ([#110](https://github.com/DevSecNinja/.github/issues/110)) ([7af578a](https://github.com/DevSecNinja/.github/commit/7af578af21fcb72a2e1961dbe79628adc75e8cf0))
* **github-release:** update release jdx/mise ( v2026.5.0 ➔ v2026.5.2 ) ([#112](https://github.com/DevSecNinja/.github/issues/112)) ([429d8e2](https://github.com/DevSecNinja/.github/commit/429d8e2096c3829bba17a8ff01b01952ffab77cc))
* **github-release:** update release jdx/mise ( v2026.5.10 ➔ v2026.5.11 ) [automerge] ([#143](https://github.com/DevSecNinja/.github/issues/143)) ([b184c9d](https://github.com/DevSecNinja/.github/commit/b184c9d202ace5ee7036dcc5aa73ea169fe2453d))
* **github-release:** update release jdx/mise ( v2026.5.2 ➔ v2026.5.3 ) ([#114](https://github.com/DevSecNinja/.github/issues/114)) ([21453b2](https://github.com/DevSecNinja/.github/commit/21453b27d66ce4df0154bda85b3c9b1588211302))
* **github-release:** update release jdx/mise ( v2026.5.3 ➔ v2026.5.4 ) ([#115](https://github.com/DevSecNinja/.github/issues/115)) ([8e503a5](https://github.com/DevSecNinja/.github/commit/8e503a50bacf8bf33cb3be16d9ed5a37ec2c176f))
* **github-release:** update release jdx/mise ( v2026.5.4 ➔ v2026.5.5 ) ([#116](https://github.com/DevSecNinja/.github/issues/116)) ([d4a7feb](https://github.com/DevSecNinja/.github/commit/d4a7febedac78532040475b493666f0fcfa3bdd1))
* **github-release:** update release jdx/mise ( v2026.5.5 ➔ v2026.5.9 ) ([#119](https://github.com/DevSecNinja/.github/issues/119)) ([ef9510d](https://github.com/DevSecNinja/.github/commit/ef9510d367d1ef839c4232b09901be1fcd20d6c2))
* **github-release:** update release jdx/mise ( v2026.5.9 ➔ v2026.5.10 ) [automerge] ([#134](https://github.com/DevSecNinja/.github/issues/134)) ([7900749](https://github.com/DevSecNinja/.github/commit/79007493465b163c417f1eec09a101551bfd8f73))
* **mise:** update tool pipx:checkov ( 3.2.526 ➔ 3.2.527 ) ([#113](https://github.com/DevSecNinja/.github/issues/113)) ([276901b](https://github.com/DevSecNinja/.github/commit/276901b72cf3c1f4244ab6f7d79466c2798a5a5a))
* **mise:** update tool pipx:checkov ( 3.2.527 ➔ 3.2.528 ) ([#117](https://github.com/DevSecNinja/.github/issues/117)) ([644da14](https://github.com/DevSecNinja/.github/commit/644da14c3536f3b64a0751cfd2c592d6dc4f1354))
* **mise:** update tool pipx:checkov ( 3.2.528 ➔ 3.2.529 ) ([#120](https://github.com/DevSecNinja/.github/issues/120)) ([1fe6ea3](https://github.com/DevSecNinja/.github/commit/1fe6ea3edb9dd68cc471b095edb542c0f1aee993))
* **mise:** update tool zizmor ( 1.25.0 ➔ 1.25.2 ) [automerge] ([#127](https://github.com/DevSecNinja/.github/issues/127)) ([f786192](https://github.com/DevSecNinja/.github/commit/f786192ac2b7fd5395b7744034cceacf5d20aaa9))
* move automerge label closer to the automerge setting ([9d9d9d5](https://github.com/DevSecNinja/.github/commit/9d9d9d5ab96592ebc94ffeaa417563eabe658d84))
* **pages:** require Cloudflare credentials for production ([827f771](https://github.com/DevSecNinja/.github/commit/827f77131e6a52e247ed5e33234eee538ff31b17))
* **renovate:** automerge github action pin prs ([897927e](https://github.com/DevSecNinja/.github/commit/897927e847a27f8450a7817bad2afd84abd8cf73))
* **renovate:** expand custom-managed dependencies to full version ([#141](https://github.com/DevSecNinja/.github/issues/141)) ([1c0531e](https://github.com/DevSecNinja/.github/commit/1c0531ec3a8f22cb0740de7584193aaebdf6b781))
* **renovate:** support non-github-releases datasources in workflow custom manager ([#131](https://github.com/DevSecNinja/.github/issues/131)) ([82e0381](https://github.com/DevSecNinja/.github/commit/82e03818b7f22efbcbec58092782c691a0a0fd1b))
* Update wrangler version to 4.92.0 ([bf64a09](https://github.com/DevSecNinja/.github/commit/bf64a09b141e6452f69515dac4366a9785020b3a))


### Reverts

* **renovate:** reverse ineffective custom.regex pin rule from [#141](https://github.com/DevSecNinja/.github/issues/141) ([#142](https://github.com/DevSecNinja/.github/issues/142)) ([40aa05b](https://github.com/DevSecNinja/.github/commit/40aa05b209811f08c51a63b61b929d11992577f3))

## [1.4.0](https://github.com/DevSecNinja/.github/compare/v1.3.0...v1.4.0) (2026-05-18)


### Features

* **ci:** add Go linting to reusable lint workflow ([#100](https://github.com/DevSecNinja/.github/issues/100)) ([52ead33](https://github.com/DevSecNinja/.github/commit/52ead33a69740e725ec35d4d92304571be0ad3df))
* **github-release:** update release golangci/golangci-lint ( v2.11.4 ➔ v2.12.0 ) ([#104](https://github.com/DevSecNinja/.github/issues/104)) ([6af6652](https://github.com/DevSecNinja/.github/commit/6af66521bcdcbd1e5318dcf4a7d3663a64b5a2d9))
* **github-release:** update release jdx/mise ( v2026.4.28 ➔ v2026.5.0 ) ([#106](https://github.com/DevSecNinja/.github/issues/106)) ([b369ce2](https://github.com/DevSecNinja/.github/commit/b369ce220cf2de0a219e4ea8d65bb07b883953e4))
* **mise:** update tool git-cliff ( 2.12.0 ➔ 2.13.1 ) ([#93](https://github.com/DevSecNinja/.github/issues/93)) ([425478e](https://github.com/DevSecNinja/.github/commit/425478e2d699b454fec58f42fedd599b70cd90e2))
* **renovate:** Add auto-merge label for DevSecNinja devcontainer digest updates ([ce1beeb](https://github.com/DevSecNinja/.github/commit/ce1beebd841bf6447e4f2e8d5c00125ae022c8fe))
* **renovate:** auto-merge DevSecNinja devcontainer digest updates ([#96](https://github.com/DevSecNinja/.github/issues/96)) ([a99ea13](https://github.com/DevSecNinja/.github/commit/a99ea137f5c05d84c3b9930402c71cb444df5405))
* **renovate:** don't assign code owners as reviewers ([094aefe](https://github.com/DevSecNinja/.github/commit/094aefe1d20d62727ffacb77edaf020e9acfa9e2))
* **renovate:** skip release-age delay for DevSecNinja packages ([#90](https://github.com/DevSecNinja/.github/issues/90)) ([5d465c7](https://github.com/DevSecNinja/.github/commit/5d465c73af753041fa876059790b127940ba9233))


### Bug Fixes

* **github-release:** update release golangci/golangci-lint ( v2.12.0 ➔ v2.12.1 ) ([#105](https://github.com/DevSecNinja/.github/issues/105)) ([e3a3962](https://github.com/DevSecNinja/.github/commit/e3a3962be6b7ec2c54125922906a8ac660af0352))
* **github-release:** update release jdx/mise ( v2026.4.17 ➔ v2026.4.18 ) ([#79](https://github.com/DevSecNinja/.github/issues/79)) ([24aae60](https://github.com/DevSecNinja/.github/commit/24aae605cdd5019df09fb0a4693cb7849a68ea3d))
* **github-release:** update release jdx/mise ( v2026.4.18 ➔ v2026.4.20 ) ([#86](https://github.com/DevSecNinja/.github/issues/86)) ([82dce5e](https://github.com/DevSecNinja/.github/commit/82dce5e7efb030b5c5f232a4b953b97a792216cd))
* **github-release:** update release jdx/mise ( v2026.4.20 ➔ v2026.4.22 ) ([#92](https://github.com/DevSecNinja/.github/issues/92)) ([e63517c](https://github.com/DevSecNinja/.github/commit/e63517c60d2f2b63cb57de89a4450de7280b82e8))
* **github-release:** update release jdx/mise ( v2026.4.22 ➔ v2026.4.28 ) ([#102](https://github.com/DevSecNinja/.github/issues/102)) ([e0f2d98](https://github.com/DevSecNinja/.github/commit/e0f2d98a1510df1804a521c2d00a26721ccd34f9))
* **lint:** exclude generated release notes from dprint ([#77](https://github.com/DevSecNinja/.github/issues/77)) ([24015c4](https://github.com/DevSecNinja/.github/commit/24015c4ebd42c5171837de7878bf92067a957cfc))
* **mise:** update tool pipx:checkov ( 3.2.522 ➔ 3.2.524 ) ([#87](https://github.com/DevSecNinja/.github/issues/87)) ([a9feb95](https://github.com/DevSecNinja/.github/commit/a9feb95cffb099fc0875c43ed40545d2eb1799eb))
* **mise:** update tool pipx:checkov ( 3.2.524 ➔ 3.2.525 ) ([#94](https://github.com/DevSecNinja/.github/issues/94)) ([839a1c8](https://github.com/DevSecNinja/.github/commit/839a1c8c27c80fea3e298096f7a51d79af53630f))
* **mise:** update tool pipx:checkov ( 3.2.525 ➔ 3.2.526 ) ([#103](https://github.com/DevSecNinja/.github/issues/103)) ([e6bee2a](https://github.com/DevSecNinja/.github/commit/e6bee2ac741e9fdf0c6243a0d1eb498c0b03ddbe))
* **renovate:** apply wait time to all dependency updates ([#98](https://github.com/DevSecNinja/.github/issues/98)) ([17f0e3d](https://github.com/DevSecNinja/.github/commit/17f0e3d9c33796531c96e5c6ecedee1f0643420d))
* **renovate:** centralize devcontainer lookup rules ([8ea6360](https://github.com/DevSecNinja/.github/commit/8ea63605001e6082c7a5664a88034b9bc219f7d5))
* **renovate:** scope devcontainer feature suppression ([c73ec21](https://github.com/DevSecNinja/.github/commit/c73ec21348764ca74c289488706faa28c99da7cb))

## [1.3.0](https://github.com/DevSecNinja/.github/compare/v1.2.0...v1.3.0) (2026-05-03)


### ⚠ BREAKING CHANGES

* **mise:** Update tool cocogitto ( 6.4.0 ➔ 7.0.0 ) ([#43](https://github.com/DevSecNinja/.github/issues/43))

### Features

* **lint:** add self lint and auto-fix callers with shared config support ([#66](https://github.com/DevSecNinja/.github/issues/66)) ([02a3e49](https://github.com/DevSecNinja/.github/commit/02a3e49acd27b55460335f3b4d1614791268be54))
* **mise:** Update tool cocogitto ( 6.4.0 ➔ 7.0.0 ) ([#43](https://github.com/DevSecNinja/.github/issues/43)) ([b6a0cad](https://github.com/DevSecNinja/.github/commit/b6a0cad05ad19c94ddc4842734fb73c954c68363))
* **mise:** update tool git-cliff ( 2.8.0 ➔ 2.12.0 ) ([#38](https://github.com/DevSecNinja/.github/issues/38)) ([085b778](https://github.com/DevSecNinja/.github/commit/085b778ad073de82dfc1e58a69c26c99149cb0e0))
* **mise:** update tool trivy ( 0.69.3 ➔ 0.70.0 ) ([#48](https://github.com/DevSecNinja/.github/issues/48)) ([81a5c41](https://github.com/DevSecNinja/.github/commit/81a5c41449c1b66180a7a8a44dd863f1a476fc08))


### Bug Fixes

* **github-release:** update release jdx/mise ( v2026.4.9 ➔ v2026.4.17 ) ([#28](https://github.com/DevSecNinja/.github/issues/28)) ([1937cb6](https://github.com/DevSecNinja/.github/commit/1937cb6586ba2d6198cc2648ed51b8dbe24d557e))
* **mise:** update tool lefthook ( 2.1.4 ➔ 2.1.6 ) ([#21](https://github.com/DevSecNinja/.github/issues/21)) ([ae88aec](https://github.com/DevSecNinja/.github/commit/ae88aec137f3fc41dc21433876a3e9e55f427184))
* **mise:** update tool pipx:checkov ( 3.2.521 ➔ 3.2.522 ) ([#73](https://github.com/DevSecNinja/.github/issues/73)) ([2b1bf6c](https://github.com/DevSecNinja/.github/commit/2b1bf6c7b9b6029b0474c8d737b61f62222cc9a7))
* **notify-irm:** remove ${{ }} templates from description blocks ([#53](https://github.com/DevSecNinja/.github/issues/53)) ([b250963](https://github.com/DevSecNinja/.github/commit/b2509636243e456253c938184dfe1855d6401e6d))
* **renovate:** pin Renovate version ranges by default ([#70](https://github.com/DevSecNinja/.github/issues/70)) ([1cf2a9c](https://github.com/DevSecNinja/.github/commit/1cf2a9c7d2546cfbc5174c9edfd2ae3c0cb8fd13))
* update title in bug_report.md ([a3db2f9](https://github.com/DevSecNinja/.github/commit/a3db2f98cd8191ce78c26bb6f34bbae6bd4510bf))
* update title in feature_request.md ([acdef53](https://github.com/DevSecNinja/.github/commit/acdef5306701c87f551282be93821755a868d90a))
* **workflows:** exclude Renovate issues from codeowner assignment ([2ad05e7](https://github.com/DevSecNinja/.github/commit/2ad05e70df7b4ecf4b998ef99588fcffafff14be))


### Miscellaneous Chores

* release 1.2.0 ([7c98ece](https://github.com/DevSecNinja/.github/commit/7c98eceeca8b5fcef8861ad4410f20235629759a))
* release 1.3.0 ([2e2c691](https://github.com/DevSecNinja/.github/commit/2e2c6919b02960b6f192de305a7fa9c015adb402))

## [1.2.0](https://github.com/DevSecNinja/.github/compare/v1.1.0...v1.2.0) (2026-05-01)

### Features

- **actions:** add notify-irm composite action ([#51](https://github.com/DevSecNinja/.github/issues/51)) ([a877d35](https://github.com/DevSecNinja/.github/commit/a877d35266a54e54ef043e60a290ed76b4d7b34e))
- **labels:** rename automerge to `merge: auto` and add release-please labels ([#45](https://github.com/DevSecNinja/.github/issues/45)) ([fa92001](https://github.com/DevSecNinja/.github/commit/fa92001d3877b58e3c8f8b0fa2f6f9230fbb0792))
- **mise:** update tool zizmor ( 1.23.1 ➔ 1.24.1 ) ([9e3203f](https://github.com/DevSecNinja/.github/commit/9e3203f70c12fe4b918fa0cd26238b553964a413))
- **mise:** update tool zizmor ( 1.23.1 ➔ 1.24.1 ) ([#39](https://github.com/DevSecNinja/.github/issues/39)) ([e3291b1](https://github.com/DevSecNinja/.github/commit/e3291b1e914c6930a726cbcdc56ccab4fcbdb61a))
- **open-pr:** add composite action to open or update PRs from working tree ([#49](https://github.com/DevSecNinja/.github/issues/49)) ([6764c0f](https://github.com/DevSecNinja/.github/commit/6764c0fb5ffc25207571b159dc255c8f77922c62))
- **renovate:** add `merge: manual` label rules ([#46](https://github.com/DevSecNinja/.github/issues/46)) ([f447e9e](https://github.com/DevSecNinja/.github/commit/f447e9eeefdcfc24fba0b4b600be4c321fa8f208))

## [1.1.0](https://github.com/DevSecNinja/.github/compare/v1.0.0...v1.1.0) (2026-05-01)

### Features

- add custom manager for Ansible inventory YAML files ([46eb1be](https://github.com/DevSecNinja/.github/commit/46eb1be9eba6a1e16b068f956880bedfe3900431))
- add host rules and registry aliases for dhi.io ([641aa02](https://github.com/DevSecNinja/.github/commit/641aa0204e8cddbad9b515b6954221309307d841))
- add labels and vulnerability alerts to Renovate configuration ([b9273f0](https://github.com/DevSecNinja/.github/commit/b9273f0e9f610757c8c6a0971218f1c0a7cc8d98))
- **config-sync:** ensure label exists before opening a PR ([1cc371b](https://github.com/DevSecNinja/.github/commit/1cc371b697c812683b878d0e2201bb1f65718424))
- **labeler:** add issue labeling via github/issue-labeler ([794bec0](https://github.com/DevSecNinja/.github/commit/794bec023309821156952f39b2ab000f5a438ce3))
- **lint:** add auto-fix mode reusable workflow and template ([f163ca1](https://github.com/DevSecNinja/.github/commit/f163ca18a0a8644c916c8a034f39335f848de491))
- **lint:** add shellcheck/shfmt exclude inputs ([17aa697](https://github.com/DevSecNinja/.github/commit/17aa6976bea066f1834c052e8da01fa19962ebfe))
- **lint:** add shellcheck/shfmt exclude inputs to reusable lint workflow ([0c4551a](https://github.com/DevSecNinja/.github/commit/0c4551a1ebe5f5332511514e4d45a9bb4df2df09))
- **mise:** update tool dprint ( 0.53.2 ➔ 0.54.0 ) ([963e1d1](https://github.com/DevSecNinja/.github/commit/963e1d1bdc261be68c68a632fe3f4dac84df43ae))
- **release-please:** wire GitHub App token + onboarding doc ([217074e](https://github.com/DevSecNinja/.github/commit/217074ec255c5d73af534576479c34844667a2d1))
- **release-please:** wire GitHub App token + onboarding doc ([e29c6a9](https://github.com/DevSecNinja/.github/commit/e29c6a934b4210dd13f909d5c5745914f584f020))
- **release:** add release-please reusable workflow ([4890fa8](https://github.com/DevSecNinja/.github/commit/4890fa871a85bacb5a6f25e56415849d33652712))
- **release:** add release-please reusable workflow ([7ed381a](https://github.com/DevSecNinja/.github/commit/7ed381a72cf3d86d34aa5db3818dd468968e46ce))
- **release:** add release-publish composite action ([ee0804b](https://github.com/DevSecNinja/.github/commit/ee0804b737700aeecd6d1b1bc85ab57107c880e3))
- **release:** add release-publish composite action ([1f5bcf2](https://github.com/DevSecNinja/.github/commit/1f5bcf20495c36c07f1040a4f79a8053a4649cdb))
- **release:** onboard .github repo to release-please ([7d8ca17](https://github.com/DevSecNinja/.github/commit/7d8ca17e0611196f47e35113f25754e0d73e7994))
- **release:** onboard .github repo to release-please ([0e0be6d](https://github.com/DevSecNinja/.github/commit/0e0be6da7f1bf0e0e331792e181417a55349e16d))
- **renovate:** add custom manager for dotfiles log.sh release pin ([aab92ba](https://github.com/DevSecNinja/.github/commit/aab92ba8d190f80d2dce8393c37b3394ee078fb3))
- **renovate:** expand auto-merge to all minor/patch updates ([78be78d](https://github.com/DevSecNinja/.github/commit/78be78dd79bc07729a7daa0bddd91ecf90c006a7))
- **todo-to-issue:** add auto_assign and label inputs, fix todo-to-issue label ([f830665](https://github.com/DevSecNinja/.github/commit/f830665929b67060bac3a65d4cfc4dde3f81a82f))
- update Renovate configuration to extend best practices and remove deprecated settings ([632d58e](https://github.com/DevSecNinja/.github/commit/632d58e4ec6b8b0d618b871d823c6f970f6bfc15))
- **workflow-templates:** pin all template refs to v1.0.0 and add changelog category ([8b63cf9](https://github.com/DevSecNinja/.github/commit/8b63cf9fda6a2ea132593ff03755d90234a250ca))

### Bug Fixes

- **checkov:** filter skipped checks from SARIF before upload ([36b12c2](https://github.com/DevSecNinja/.github/commit/36b12c20b17e9ae1d596524928fae013cd9a4cbb))
- **config-sync:** replace stash with force-checkout and restore from tmp ([26b001e](https://github.com/DevSecNinja/.github/commit/26b001eb16d0f67887e26dfab340573a6398efce))
- **config-sync:** stash untracked files before branch checkout and auto-create label ([b9b199e](https://github.com/DevSecNinja/.github/commit/b9b199e6ef225c6e8da6ded4da2cf2c492f6d94e))
- **github-release:** update release jdx/mise ( v2026.4.5 ➔ v2026.4.9 ) ([bb51292](https://github.com/DevSecNinja/.github/commit/bb51292e9a07d5e6d1a512047949bf07028388e1))
- **mise:** update tool pipx:checkov ( 3.2.513 ➔ 3.2.521 ) ([48fd48b](https://github.com/DevSecNinja/.github/commit/48fd48b1d523ecd73bf1fa99a5d4dfcbb5b1b115))
- **mise:** update tool shfmt ( 3.13.0 ➔ 3.13.1 ) ([f268d08](https://github.com/DevSecNinja/.github/commit/f268d0881372f838b16d32c3f92a14665237bbac))
- **renovate:** auto-merge github-actions pinDigest updates ([5979dc3](https://github.com/DevSecNinja/.github/commit/5979dc3c548db482fd2fa730c312bec33caa6f00))
- **workflow-templates:** update event types format in assign-issue-to-codeowners.yml ([edb5985](https://github.com/DevSecNinja/.github/commit/edb5985189b734443c2948205d52939cdc24a6e9))
- **workflows:** quote IDENTIFIERS expression in todo-to-issue workflow ([27869fe](https://github.com/DevSecNinja/.github/commit/27869febccdd16c256414c265650ec3ba0aba04e))

## [1.0.0] - 2026-04-21

### Bug Fixes

- Update devcontainer image to use the latest version from DevSecNinja ([`3690eec`](https://github.com/DevSecNinja/.github/commit/3690eecaef2987ec2c78be17243d21178fab299f))
- Include issue title in assignment log for CODEOWNERS workflow ([`67c91ca`](https://github.com/DevSecNinja/.github/commit/67c91ca89bb02fcd8cb0be748f85bef6625cd6a8))
- Set default issue number to 0 in CODEOWNERS assignment workflow ([`864019e`](https://github.com/DevSecNinja/.github/commit/864019e0a1f7c40f34c139a810075077edbc0570))
- Set default value for issue number input in CODEOWNERS workflow ([`dd2a9be`](https://github.com/DevSecNinja/.github/commit/dd2a9be318e8d99d5af46009ed75dbdf3c554721))
- Update workflow reference for issue assignment ([`e6ad720`](https://github.com/DevSecNinja/.github/commit/e6ad720e4a00a5b1563d0f20e9c08435389146f6))
- Validate issue number input for manual assignment in CODEOWNERS workflow ([`07093eb`](https://github.com/DevSecNinja/.github/commit/07093eb3b8525e0b6dc8165a1e3230e4ccd4bccc))
- Update workflow reference to main commit ([`39481d1`](https://github.com/DevSecNinja/.github/commit/39481d121b64ed09c8e44d291c2948510262bcd2))
- Refactor workflow template properties to use JSON format for consistency ([`23f2f2a`](https://github.com/DevSecNinja/.github/commit/23f2f2a58297fbad9de8b8eed84217e99ba9f4f1))
- **github-release**: Update release jdx/mise ( v2026.4.3 ➔ v2026.4.5 ) ([`0a26e00`](https://github.com/DevSecNinja/.github/commit/0a26e0036ff47b1c45108a583f26aa71a6c033cf))
- **renovate**: Match mise-version input in workflows custom manager ([`9dec6d6`](https://github.com/DevSecNinja/.github/commit/9dec6d696e89ea3f56a5afa505d6a0365cd736b3))
- Remove filter_commits in cog.toml ([`ce60b28`](https://github.com/DevSecNinja/.github/commit/ce60b28bdc291c58ab62ce2838f85a1fe3a955bb))
- Ignore 'Initial commit' in cliff.toml and cog.toml templates ([`c6aae32`](https://github.com/DevSecNinja/.github/commit/c6aae32bab483af61d6622da87aca9e69c8cfcb3))
- Rename README.md to profile/README.md ([`8f8e434`](https://github.com/DevSecNinja/.github/commit/8f8e43411d66cf781fcb53de0ee39ccea6a4971c))

### CI/CD

- **github-action**: Pin action actions/github-script to 3a2844b ([`7480cde`](https://github.com/DevSecNinja/.github/commit/7480cded15399153cefdcf4d9203379cd7cd2f93))
- **github-action**: Update action github/codeql-action ( v4.35.1 ➔ v4.35.2 ) ([`ad09cc2`](https://github.com/DevSecNinja/.github/commit/ad09cc2a8d88afc7e653d53bcd895c02a5b39d9b))
- **github-action**: Pin action devsecninja/.github to 195660c ([`2a12818`](https://github.com/DevSecNinja/.github/commit/2a12818f2dcaaef0b366ce42911bbb49b0d4576d))

### Documentation

- Add ADR requiring caller-owned versions for reusable workflows ([`ca4dc5a`](https://github.com/DevSecNinja/.github/commit/ca4dc5aca0d606951f6ae6d0424c750458294724))

### Features

- Add guide for writing Conventional Commit messages and release process ([`78e85e5`](https://github.com/DevSecNinja/.github/commit/78e85e5c91dd19a51ffba3e912aa928f412c1c21))
- Add issue number input for manual assignment in CODEOWNERS workflow ([`d70256f`](https://github.com/DevSecNinja/.github/commit/d70256f00b8cd2fabca5d80abe0621e010111eb6))
- Add reusable workflow for auto-assigning issues to CODEOWNERS ([`2978f7f`](https://github.com/DevSecNinja/.github/commit/2978f7f87d39870cb8193069a2f1f01d55dfc6ea))
- Add basic devcontainer configuration ([`82da39f`](https://github.com/DevSecNinja/.github/commit/82da39ff9a11d2f48caa9295d85e6cf30c438900))
- Add label-sync caller workflow for .github repo itself ([`a5d8515`](https://github.com/DevSecNinja/.github/commit/a5d8515325b15f5a5c744b2b1de92f4526b77650))
- Add vulnerabilityAlerts and lockFileMaintenance to base config ([`34679b0`](https://github.com/DevSecNinja/.github/commit/34679b04bb28aad4310d7d9138201015692ca281))
- Add assigneesFromCodeOwners and reviewersFromCodeOwners to base config ([`c799d8d`](https://github.com/DevSecNinja/.github/commit/c799d8dcb94f35c63e8f60ac12c91cdf24aa80a9))
- Add renovate.json5 to config-sync files and devcontainer template ([`5f5d5e6`](https://github.com/DevSecNinja/.github/commit/5f5d5e62490152525df9a5b979da2cb50a07ce87))
- Add cliff.toml, cog.toml, and .gitignore to config-sync templates ([`0b71da2`](https://github.com/DevSecNinja/.github/commit/0b71da279304b018d564fe36a359bfef08110451))
- Add sync-templates support to config-sync and workflow templates ([`e744bc0`](https://github.com/DevSecNinja/.github/commit/e744bc05bb096d6356cc913900ff62482e656046))
- Add pull-based config-sync workflow and config-drift lint check ([`57ab8ec`](https://github.com/DevSecNinja/.github/commit/57ab8ec508bdf5f3e5f17f22b6ee154137ee42ac))
- Add org-level GitHub defaults and base labels ([`e665ddd`](https://github.com/DevSecNinja/.github/commit/e665dddd3ae923443196ecbb322a8fd938b7bfb9))
- Add config-sync files, templates, and sync workflow ([`8beef0b`](https://github.com/DevSecNinja/.github/commit/8beef0b783bc25681ce3b87d2eb04cbcf5eabb6c))
- Add reusable lint and utility workflows ([`642f2ff`](https://github.com/DevSecNinja/.github/commit/642f2ff1c398d036f0f93338aaf429a98551057d))
- Add support for gomod in Renovate configuration ([`913b2a6`](https://github.com/DevSecNinja/.github/commit/913b2a66c537fde1783c1b245c41c581184651c2))
- Add Renovate base config ([`6ba8f69`](https://github.com/DevSecNinja/.github/commit/6ba8f698b1525c7c934f0e5471735ebfd92e9926))
- Include Renovate configs ([`95fb09c`](https://github.com/DevSecNinja/.github/commit/95fb09c4295dd957205b9c9cdae79968c2655561))
- Revise README to include personal and professional details ([`49aba34`](https://github.com/DevSecNinja/.github/commit/49aba34aefe5a38a617f4838016ae2ba2c8df9fc))

### Miscellaneous

- Add dprint config for changelog formatting ([`ba7a40c`](https://github.com/DevSecNinja/.github/commit/ba7a40c1f37c996b7c9de09d51ea795c719c3624))
- Add mise, cog, and git-cliff config for releases ([`84a6f06`](https://github.com/DevSecNinja/.github/commit/84a6f06c6e3de939e7b95bff58c0af85a84fddd4))
- Standardize to central Renovate config ([`195660c`](https://github.com/DevSecNinja/.github/commit/195660c2cde322b4f9402a20be4b2dac2fef77e0))
- Remove .gitignore from config-sync templates ([`bfd54a0`](https://github.com/DevSecNinja/.github/commit/bfd54a05facff426e416622da1e786e6fe998dc0))
- Remove lint-zizmor.yml (consolidated into lint.yml) ([`9d70999`](https://github.com/DevSecNinja/.github/commit/9d70999b12a121517fcc40c0e3839479b9bd7b49))
- Remove lint-trivy-fs.yml (consolidated into lint.yml) ([`b4d416a`](https://github.com/DevSecNinja/.github/commit/b4d416a1f145368b2b3778cf5d6b5638daf9df0f))
- Remove lint-checkov.yml (consolidated into lint.yml) ([`5b34118`](https://github.com/DevSecNinja/.github/commit/5b341185275663d5f3eb36cf129adcdc8fb7f827))
- Remove lint-shfmt.yml (consolidated into lint.yml) ([`790c99e`](https://github.com/DevSecNinja/.github/commit/790c99e257d97e0944d5bc8587290b7c37de4180))
- Remove sync.yml config (no longer using repo-file-sync-action) ([`eb5f870`](https://github.com/DevSecNinja/.github/commit/eb5f87019dcb7ae68c1a6cea6b7756e974b669d0))
- Remove config-sync workflow (BetaHuhn/repo-file-sync-action is unmaintained) ([`43c932c`](https://github.com/DevSecNinja/.github/commit/43c932c734cd240b4012b851a6b33a38f96c9655))
- Remove lint-shellcheck.yml (consolidated into lint.yml) ([`b2b4a87`](https://github.com/DevSecNinja/.github/commit/b2b4a8770a131adbfa93e17e35217195f3ede7fa))
- Remove lint-gitleaks.yml (consolidated into lint.yml) ([`86e0fac`](https://github.com/DevSecNinja/.github/commit/86e0facf4784e18c768ddc5cf5238083d6cff419))
- Remove lint-actionlint.yml (consolidated into lint.yml) ([`c2e91f7`](https://github.com/DevSecNinja/.github/commit/c2e91f7b12eda40a2575cae54549ba3ac40170bf))
- Remove lint-yamllint.yml (consolidated into lint.yml) ([`d671d36`](https://github.com/DevSecNinja/.github/commit/d671d3605677bc489f27dc62422f671e3ca9a6e6))
- Remove lint-yamlfmt.yml (consolidated into lint.yml) ([`ff22335`](https://github.com/DevSecNinja/.github/commit/ff22335d9809d42eca2565dfe82f1e8d06c8a8f8))
- Remove lint-dprint.yml (consolidated into lint.yml) ([`a7e0d3a`](https://github.com/DevSecNinja/.github/commit/a7e0d3a7c65e367d9659fedc9591a0aa50a436b7))

### Refactoring

- Consolidate 10 lint workflows into single reusable workflow ([`1746a42`](https://github.com/DevSecNinja/.github/commit/1746a429e5aa102dc7a69eb4da1cc4af21b557f7))
