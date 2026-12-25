{
  description = "A self-hosted daily newspaper made of panels";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      nixpkgs,
      flake-utils,
      ...
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        inherit (pkgs) lib;
        inherit (pkgs.beamPackages) erlang;
        # esqlite builds its SQLite NIF with the `pc` rebar3 plugin.
        rebar3 = pkgs.rebar3WithPlugins { globalPlugins = [ pkgs.beamPackages.pc ]; };

        # Finds the article in a web page.
        trafilatura = pkgs.python3Packages.trafilatura;

        # Gleam dependencies, fetched from Hex by the checksums in
        # manifest.toml, so the build needs no network.
        manifest = builtins.fromTOML (builtins.readFile ./manifest.toml);
        hexPackages = builtins.filter (p: p.source == "hex") manifest.packages;
        fetchHex =
          p:
          pkgs.fetchurl {
            url = "https://repo.hex.pm/tarballs/${p.name}-${p.version}.tar";
            sha256 = lib.toLower p.outer_checksum;
          };
        unpackDeps = lib.concatMapStrings (p: ''
          mkdir -p build/packages/${p.name}
          tar -xOf ${fetchHex p} contents.tar.gz | tar -xzf - -C build/packages/${p.name}
        '') hexPackages;
        packagesToml = pkgs.writeText "packages.toml" (
          "[packages]\n" + lib.concatMapStrings (p: "${p.name} = \"${p.version}\"\n") hexPackages
        );

        # Source, deps and toolchain shared by the package and the checks.
        gleamArgs = {
          version = (builtins.fromTOML (builtins.readFile ./gleam.toml)).version;
          src = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./gleam.toml
              ./manifest.toml
              ./src
              ./test
              ./dev
              ./priv
              # Read by the tests, so the documented settings stay valid.
              ./gazeta.example.toml
              ./examples
            ];
          };
          nativeBuildInputs = [
            pkgs.gleam
            erlang
            rebar3
            # Run by the tests.
            trafilatura
          ];
          configurePhase = ''
            runHook preConfigure
            export HOME=$TMPDIR
            ${unpackDeps}
            install -m 644 ${packagesToml} build/packages/packages.toml
            runHook postConfigure
          '';
        };
        gleamCheck =
          name: script:
          pkgs.stdenv.mkDerivation (
            gleamArgs
            // {
              pname = "gazeta-${name}";
              buildPhase = script;
              installPhase = "touch $out";
            }
          );

        gazeta = pkgs.stdenv.mkDerivation (
          gleamArgs
          // {
            pname = "gazeta";
            nativeBuildInputs = gleamArgs.nativeBuildInputs ++ [ pkgs.makeWrapper ];
            buildPhase = ''
              runHook preBuild
              gleam export erlang-shipment
              runHook postBuild
            '';
            installPhase = ''
              runHook preInstall
              mkdir -p $out/lib $out/bin
              cp -r build/erlang-shipment $out/lib/gazeta
              makeWrapper $out/lib/gazeta/entrypoint.sh $out/bin/gazeta \
                --add-flags run \
                --prefix PATH : ${lib.makeBinPath [ erlang trafilatura ]}
              runHook postInstall
            '';
            meta = {
              description = "A self-hosted daily newspaper made of panels";
              license = lib.licenses.gpl3Plus;
              mainProgram = "gazeta";
            };
          }
        );
      in
      {
        packages.default = gazeta;

        apps.default = flake-utils.lib.mkApp { drv = gazeta; };

        checks = {
          inherit gazeta;
          fmt = gleamCheck "fmt" "gleam format --check src test dev";
          # Erlang wants CA certificates before any request, even over http.
          test = gleamCheck "test" ''
            export ERL_FLAGS="-public_key cacerts_path '\"${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt\"'"
            gleam test
          '';
        };

        devShells.default = pkgs.mkShell {
          packages = with pkgs; [
            gleam
            erlang
            rebar3
            just
            watchexec
            sqlite
            trafilatura
          ];
        };

        formatter = pkgs.nixfmt;
      }
    );
}
