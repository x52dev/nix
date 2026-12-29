{ callPackage, runCommand }:

let
  checker = callPackage ./cargo-check-external-types.nix { };
in
runCommand "x52-just" { } ''
  mkdir -p "$out"
  substitute ${./src/rust.just} "$out/rust.just" \
    --replace-fail 'cargo-check-external-types' '${checker}/bin/cargo-check-external-types'
''
