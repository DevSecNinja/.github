# Contributing

Thanks for your interest in a DevSecNinja project. Contributions are welcome,
whether it's a bug report, an idea or a pull request.

This is the default guide for every DevSecNinja repository. A repository with
its own `CONTRIBUTING.md` overrides it.

## Reporting a security issue

Please don't open a public issue for a vulnerability. Follow the
[security policy](https://github.com/DevSecNinja/.github/blob/main/.github/SECURITY.md)
and report it privately instead.

## Opening an issue

Open an issue from the repository's **Issues** tab and pick the template that
fits. Fill in the sections so the problem can be reproduced or the idea
understood. For anything bigger than a small fix, please open an
issue before starting on a pull request, so we can agree on the approach first.

## Opening a pull request

1. Fork the repository and create a branch from the default branch.
2. Keep the change focused on one thing. Small pull requests get reviewed
   faster.
3. Run the repository's linters and tests before pushing, as described in its
   README. Tools are usually managed by [mise](https://mise.jdx.dev/); when the
   repository has a lefthook config, `mise exec -- lefthook run pre-commit`
   runs the linters.
4. Open the pull request, fill in the template and link the issue it resolves,
   for example `Closes #123`.

### Pull request title

Pull requests are squash-merged, so the title becomes the commit message on the
default branch and drives the changelog and version bump. Write it as a
[Conventional Commit](https://www.conventionalcommits.org):
`type(scope): description`, for example `fix(lint): handle empty config`.

Use `feat`, `fix`, `docs`, `ci`, `chore`, `refactor`, `perf` or `test`. Mark a
breaking change with `!`, for example `feat!: require a version input`.

### Signed commits

Commits must be signed. See GitHub's guide on
[signing commits](https://docs.github.com/en/authentication/managing-commit-signature-verification/signing-commits).

### CI on pull requests from forks

GitHub Actions workflows on a pull request from a fork may wait for a
maintainer to approve them, for example on your first contribution. If the
pull request shows that workflows are awaiting approval, there's nothing wrong
with your change; they run once a maintainer approves them.

## License

By contributing, you agree that your contribution is licensed under the license
in the repository's `LICENSE` file.
