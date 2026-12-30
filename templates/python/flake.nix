{
  description = "Python data shell: pandas, numpy, scipy, matplotlib, plotly, sqlalchemy, ...";

  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in {
      devShells = forAllSystems (pkgs:
        let
          python = pkgs.python314;

          libraries = ps: with ps; [
            pandas
            numpy
            scipy
            matplotlib
            plotly
            sqlalchemy
            clickhouse-connect
            sklearn-compat
          ];

          # pandas-ta was removed from nixpkgs unstable ("abandoned upstream");
          # vendored here from the last nixpkgs 26.05 derivation.
          pandas-ta = ps: ps.buildPythonPackage rec {
            pname = "pandas-ta";
            version = "0.3.14b";
            pyproject = true;

            src = pkgs.fetchurl {
              # pandas-ta.dev no longer resolves and PyPI dropped 0.3.x, so the
              # Wayback Machine copy is the only source. It rate-limits (HTTP
              # 429); if the download fails, wait and retry, or add a tarball
              # you already have: nix-store --add-fixed sha256 pandas_ta-0.3.14b.tar.gz
              urls = [
                "https://web.archive.org/web/2025id_/https://www.pandas-ta.dev/assets/zip/pandas_ta-${version}.tar.gz"
                "https://www.pandas-ta.dev/assets/zip/pandas_ta-${version}.tar.gz"
              ];
              hash = "sha256-D6Na7IMdKBXqMLhxaIqNIKdrKIp74tJswAw1zYwJqZM=";
            };

            postPatch = ''
              substituteInPlace pandas_ta/momentum/squeeze_pro.py \
                --replace-fail "import NaN" "import nan"

              # setuptools in nixpkgs unstable no longer ships pkg_resources;
              # replace the pkg_resources-based version lookup with a literal.
              sed -i '/^from pkg_resources import/,/^version = __version__ = _dist.version$/c\version = __version__ = "${version}0"' \
                pandas_ta/__init__.py
            '';

            build-system = [ ps.setuptools ];

            dependencies = with ps; [
              numpy
              pandas
              python-dateutil
              pytz
              setuptools
              six
            ];

            doCheck = false;
            pythonImportsCheck = [ "pandas_ta" ];
          };

          mkShell = extra: pkgs.mkShellNoCC {
            packages = [ (python.withPackages (ps: libraries ps ++ extra ps)) ];

            shellHook = ''
              echo "$(python --version)"
            '';
          };
        in {
          default = mkShell (ps: [ ]);

          # Same libraries plus pandas-ta. Kept out of the default shell so its
          # fragile download cannot break projects that do not use it.
          # Select it in .envrc with `use flake .#ta`.
          ta = mkShell (ps: [ (pandas-ta ps) ]);
        });
    };
}
