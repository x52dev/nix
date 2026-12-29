{ fetchFromGitHub, rustPlatform }:

rustPlatform.buildRustPackage {
  pname = "cargo-check-external-types";
  version = "0.5.0-unstable-2026-12-29";

  # Use the same JSON 61 build as x52dev/actions until upstream releases it.
  # https://github.com/awslabs/cargo-check-external-types/pull/252
  src = fetchFromGitHub {
    owner = "x52dev";
    repo = "cargo-check-external-types";
    rev = "23634c25540a8120ded9e0c7e03cdf7409db48e3";
    hash = "sha256-EC9IyVB503GzzBudT+Ua4tI0fqDBlIocsBs/5B0e75A=";
  };

  cargoHash = "sha256-ksI0QillCSQtUMjZ0Q7aufYjU2atOZ5ScaKHV7ev2Ck=";

  # The integration tests require nightly rustdoc. Nix builds with stable Rust.
  cargoTestFlags = [
    "--lib"
    "--bins"
  ];
}
