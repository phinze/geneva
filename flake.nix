{
  description = "phosphor-canvas - tilted-3D-pixel wallpaper engine for macOS";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        isDarwin = pkgs.stdenv.isDarwin;
      in
      {
        devShells.default = pkgs.mkShell {
          packages = pkgs.lib.optionals isDarwin (with pkgs; [
            swiftlint
            swift-format
          ]);

          # Swift, metal, and codesign come from Xcode Command Line Tools.
          # Unset nix's SDK vars so the system toolchain resolves cleanly.
          shellHook = ''
            unset SDKROOT DEVELOPER_DIR
          '' + pkgs.lib.optionalString (!isDarwin) ''
            echo "NOTE: phosphor-canvas is a macOS-only project."
            echo "This shell provides common tools but no Swift toolchain."
          '';
        };
      }
    );
}
