# Set up x52-release-tools

In a Rust workspace, release-plz opens the release PR and publishes crates to crates.io. The x52 tools update the changelogs and GitHub releases. Choose when to publish the GitHub release.

- [oas3-rs](https://github.com/x52dev/oas3-rs/blob/main/.github/workflows/release.yml) publishes each release as soon as the changelog notes are in place.
- [inspect-cert-chain](https://github.com/x52dev/inspect-cert-chain/blob/main/.github/workflows/release.yml) and [protobug](https://github.com/x52dev/protobug/blob/main/.github/workflows/release.yml) leave the release in draft while CI uploads binaries. A maintainer then publishes it, which starts the [Homebrew update](#update-the-homebrew-tap).

## Add a release shell

Add this input to `flake.nix`. The [oas3-rs flake](https://github.com/x52dev/oas3-rs/blob/main/flake.nix) already defines the `nixpkgs` and `flake-parts` inputs that it follows.

```nix
inputs.x52 = {
  url = "github:x52dev/nix";
  inputs.nixpkgs.follows = "nixpkgs";
  inputs.flake-parts.follows = "flake-parts";
};
```

Add `ci-release` to the flake-parts `perSystem` function. Include `inputs'` in its arguments.

```nix
perSystem = { pkgs, inputs', ... }: {
  devShells.ci-release = pkgs.mkShell {
    packages = [ inputs'.x52.packages.x52-release-tools ];
  };
};
```

The package supplies Git, GitHub CLI, jq, Python, and shell utilities. Install Rust separately for `cargo metadata`. Run these checks from the workspace root and commit the updated `flake.lock` with `flake.nix`.

```sh
nix develop .#ci-release -c cargo metadata --format-version=1 --no-deps
nix develop .#ci-release -c x52-update-release-notes --help
```

## Prepare the changelogs

In [`.release-plz.toml`](https://github.com/x52dev/oas3-rs/blob/main/.release-plz.toml), disable release-plz changelog generation and start GitHub releases as drafts. The x52dev projects also create draft PRs with the `release` label. Create that label if you use this configuration.

```toml
[workspace]
changelog_update = false
dependencies_update = false
pr_draft = true
git_release_draft = true
pr_labels = ["release"]
```

Keep a `CHANGELOG.md` next to each released package's `Cargo.toml`. Use the exact heading `## Unreleased` and plain version numbers for previous releases.

```markdown
# Changelog

## Unreleased

- Add support for a new output format.

## 1.2.0

- Fix the default output path.
```

When release-plz opens a PR, `x52-bump-changelogs` checks out its branch and moves the unreleased entries under a new version heading. It also updates links that use the previous version in the package README. It commits and pushes any changes. It skips packages with no changelog, no `## Unreleased` heading, or an existing heading for the new version.

## Publish after updating the notes

Use the [oas3-rs workflow](https://github.com/x52dev/oas3-rs/blob/main/.github/workflows/release.yml) as `.github/workflows/release.yml`. Allow GitHub Actions to create pull requests in the repository settings. Configure crates.io trusted publishing for this repository and workflow for each crate. The auth step uses `id-token: write` to obtain a short-lived registry token.

```yaml
name: Release

on:
  push:
    branches: [main]

permissions:
  contents: write
  pull-requests: write
  id-token: write

jobs:
  release:
    name: Release
    runs-on: ubuntu-latest

    steps:
      - uses: actions/checkout@v7.0.1
        with:
          fetch-depth: 0
          persist-credentials: true

      - name: Install Rust
        uses: actions-rust-lang/setup-rust-toolchain@v2.0.1

      - name: Authenticate with crates.io
        uses: rust-lang/crates-io-auth-action@v1.0.6
        id: auth

      - name: release-plz
        uses: release-plz/action@v0.5.148
        env:
          GITHUB_TOKEN: ${{ github.token }}
          CARGO_REGISTRY_TOKEN: ${{ steps.auth.outputs.token }}
        id: release-plz

      - name: Install Nix
        if: ${{ steps.release-plz.outputs.prs_created == 'true' || steps.release-plz.outputs.releases_created == 'true' }}
        uses: nixbuild/nix-quick-install-action@v35

      - name: Enter Nix devshell
        if: ${{ steps.release-plz.outputs.prs_created == 'true' || steps.release-plz.outputs.releases_created == 'true' }}
        uses: nicknovitski/nix-develop@v1.2.1
        with:
          arguments: .#ci-release

      - name: Bump changelog versions
        if: ${{ steps.release-plz.outputs.prs_created == 'true' }}
        env:
          GH_TOKEN: ${{ github.token }}
          RELEASE_PLZ_PR_JSON: ${{ steps.release-plz.outputs.pr }}
        run: x52-bump-changelogs

      - name: Update release notes
        if: ${{ steps.release-plz.outputs.releases_created == 'true' }}
        env:
          GH_TOKEN: ${{ github.token }}
          RELEASE_PLZ_RELEASES_JSON: ${{ steps.release-plz.outputs.releases }}
        run: x52-update-release-notes --then-undraft
```

Keep the checkout credentials so the changelog step can push to the PR branch. Pass the single `pr` object to the changelog step and the `releases` array to the notes step.

After merge, `x52-update-release-notes` copies each package's matching version section to its GitHub release. With `--then-undraft`, it publishes each release only after the notes update succeeds. A missing file skips that release. A missing or empty section uses a fallback note and still permits publication.

## Wait for binary uploads

For a project that ships binaries, adapt the [inspect-cert-chain workflow](https://github.com/x52dev/inspect-cert-chain/blob/main/.github/workflows/release.yml). Replace the last step above with these two steps to keep the release in draft and post its link on the merged PR.

```yaml
- name: Update release notes
  if: ${{ steps.release-plz.outputs.releases_created == 'true' }}
  env:
    GH_TOKEN: ${{ github.token }}
    RELEASE_PLZ_RELEASES_JSON: ${{ steps.release-plz.outputs.releases }}
  run: x52-update-release-notes

- name: Comment on release PR
  if: ${{ steps.release-plz.outputs.releases_created == 'true' }}
  env:
    GH_TOKEN: ${{ github.token }}
    RELEASES_JSON: ${{ steps.release-plz.outputs.releases }}
  run: x52-comment-release-pr "$RELEASES_JSON" "$GITHUB_SHA"
```

Add this block to `jobs.release` alongside `steps` so the upload and comment jobs can read the release-plz outputs.

```yaml
outputs:
  releases: ${{ steps.release-plz.outputs.releases }}
  releases_created: ${{ steps.release-plz.outputs.releases_created }}
```

1. Run `upload-assets` with `needs: release` and `if: ${{ needs.release.outputs.releases_created == 'true' }}`. Give it `contents: write` to upload the archives and SHA-256 checksums. Build from the release tag. The single-binary examples use `fromJSON(needs.release.outputs.releases)[0].tag`. For multiple releases, select the entry by `package_name`.
2. Run a final job with `needs: [release, upload-assets]` and the same condition. Give it `contents: write` and `pull-requests: write`. Check out the repository, install Nix, enter `.#ci-release` again, and add this step.

```yaml
- name: Comment on release PR
  env:
    GH_TOKEN: ${{ github.token }}
    RELEASES_JSON: ${{ needs.release.outputs.releases }}
  run: x52-comment-release-assets-uploaded "$RELEASES_JSON" "$GITHUB_SHA"
```

Both commands use `GITHUB_REPOSITORY` and the merge SHA (default `GITHUB_SHA`) to find the merged PR. Each updates its own marked comment on retry. Once the upload confirmation appears, check the assets and publish the draft on GitHub.

## Update the Homebrew tap

Use a separate workflow on `release` with `types: [published]`. Follow [inspect-cert-chain](https://github.com/x52dev/inspect-cert-chain/blob/main/.github/workflows/update-homebrew-tap.yml) for tags like `v0.0.43` or [protobug](https://github.com/x52dev/protobug/blob/main/.github/workflows/update-homebrew-tap.yml) for tags like `protobug-v0.3.6`.

Install the updater GitHub App on `x52dev/homebrew-tap` with write access to contents and pull requests. Set the `HOMEBREW_TAP_APP_CLIENT_ID` variable and `HOMEBREW_TAP_APP_PRIVATE_KEY` secret in the source repository.

In the workflow, check out the source at the release tag, install Nix, and enter `.#ci-release`. Use the app token for both the tap checkout and `GH_TOKEN`. Run the command from the source workspace so Cargo reads the released package.

```yaml
- name: Create Homebrew tap token
  id: homebrew-tap-token
  uses: actions/create-github-app-token@v3.4.0
  with:
    client-id: ${{ vars.HOMEBREW_TAP_APP_CLIENT_ID }}
    private-key: ${{ secrets.HOMEBREW_TAP_APP_PRIVATE_KEY }}
    owner: x52dev
    repositories: homebrew-tap
    permission-contents: write
    permission-pull-requests: write

- name: Check out Homebrew tap
  uses: actions/checkout@v7.0.1
  with:
    repository: x52dev/homebrew-tap
    token: ${{ steps.homebrew-tap-token.outputs.token }}
    path: homebrew-tap
    persist-credentials: true

- name: Update Homebrew tap
  env:
    GH_TOKEN: ${{ steps.homebrew-tap-token.outputs.token }}
    RELEASE_TAG: ${{ github.event.release.tag_name }}
    X52_HOMEBREW_TAP_DIRECTORY: ${{ github.workspace }}/homebrew-tap
  run: >-
    x52-update-homebrew-tap --package inspect-cert-chain
    --version "${RELEASE_TAG#v}" --tag "$RELEASE_TAG"
```

Keep the full tag for `--tag`. Strip the package's tag prefix for `--version`, for example `${RELEASE_TAG#protobug-v}`. If you already have release-plz output, use `--releases "$RELEASE_PLZ_RELEASES_JSON"` in place of both flags.

### Prepare the formula

Create [`Formula/<formula>.rb`](https://github.com/x52dev/homebrew-tap/blob/main/Formula/inspect-cert-chain.rb) in the tap first. The updater replaces only the contents of marked blocks. Keep install and test code outside them.

```ruby
# x52-release-tools: begin metadata
desc "OpenSSL-like text output for debugging certificate chains"
homepage "https://github.com/x52dev/inspect-cert-chain"
version "0.0.43"
license "MIT OR Apache-2.0"
# x52-release-tools: end metadata

on_macos do
  # x52-release-tools: begin macos artifacts
  # x52-release-tools: end macos artifacts
end
```

Use exactly one `metadata` or `version` block. The metadata block requires a Cargo description, homepage or repository URL, license, and matching version. To maintain the other fields by hand, wrap only the version line in `# x52-release-tools: begin version` and `# x52-release-tools: end version`.

Include at least one OS block. Each generates both Arm and Intel download URLs and checksums. The updater accepts mixed-case markers and writes lowercase OS names.

| Block             | Required targets                                        |
| ----------------- | ------------------------------------------------------- |
| `macos artifacts` | `aarch64-apple-darwin`, `x86_64-apple-darwin`           |
| `linux artifacts` | `aarch64-unknown-linux-gnu`, `x86_64-unknown-linux-gnu` |

Upload `<package>-<target>.tar.gz` and either `<package>-<target>.tar.gz.sha256` or `<package>-<target>.sha256` for each target. Use `--formula` or `--asset-prefix` if the formula name or archive prefix differs from the package name.

The updater pushes `release/homebrew-<formula>-<version>` and opens a PR against `main`. A retry reuses the remote branch. Use `--tap`, `--base`, `--tap-directory`, or `--source-repository` to override the repository, base branch, checkout path, or source repository.
