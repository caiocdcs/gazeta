{
  description = "A self-hosted daily newspaper made of panels";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
      ...
    }:
    {
      # `services.gazeta`; see nix/module.nix.
      nixosModules.default = import ./nix/module.nix self;
    }
    // flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        inherit (pkgs) lib;
        # Without the graphical tools, which need a gigabyte.
        inherit (pkgs.beamMinimalPackages) erlang;
        # esqlite builds its SQLite NIF with the `pc` rebar3 plugin.
        rebar3 = pkgs.rebar3WithPlugins { globalPlugins = [ pkgs.beamMinimalPackages.pc ]; };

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

        # What is in manifest.toml, for the audit. Not osv-scanner's own format:
        # it skips Hex packages there without a word.
        sbom = pkgs.writeText "sbom.cdx.json" (
          builtins.toJSON {
            bomFormat = "CycloneDX";
            specVersion = "1.5";
            version = 1;
            components = map (p: {
              type = "library";
              inherit (p) name version;
              purl = "pkg:hex/${p.name}@${p.version}";
            }) hexPackages;
          }
        );
        audit = pkgs.writeShellApplication {
          name = "audit";
          runtimeInputs = [ pkgs.osv-scanner ];
          text = "osv-scanner scan source --lockfile ${sbom}";
        };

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
                --prefix PATH : ${
                  lib.makeBinPath [
                    erlang
                    trafilatura
                    pkgs.coreutils
                  ]
                }
              runHook postInstall
            '';
            meta = {
              description = "A self-hosted daily newspaper made of panels";
              license = lib.licenses.gpl3Plus;
              mainProgram = "gazeta";
            };
          }
        );

        # Loaded into Docker or Podman by `just container`.
        container = pkgs.dockerTools.streamLayeredImage {
          name = "gazeta";
          tag = "latest";
          contents = [
            pkgs.dockerTools.caCertificates
            # Starts trafilatura.
            pkgs.dockerTools.binSh
          ];
          extraCommands = "mkdir -m 1777 tmp data";
          config = {
            Entrypoint = [ (lib.getExe gazeta) ];
            Env = [
              "GAZETA_DATA_DIR=/data"
              "HOME=/tmp"
              "LANG=C.UTF-8"
            ];
            User = "1000:1000";
            ExposedPorts."8000/tcp" = { };
            Volumes."/data" = { };
            Labels."org.opencontainers.image.source" = "https://github.com/caiocdcs/gazeta";
          };
        };

        # The service of a machine with the module, to see that it builds.
        nixos = nixpkgs.lib.nixosSystem {
          modules = [
            self.nixosModules.default
            {
              nixpkgs.hostPlatform = system;
              system.stateVersion = "26.11";
              services.gazeta = {
                enable = true;
                settings.settings.panels.news.type = "news";
              };
            }
          ];
        };
      in
      {
        packages = {
          default = gazeta;
        }
        // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux { inherit container; };

        apps = {
          default = flake-utils.lib.mkApp { drv = gazeta; };
          audit = flake-utils.lib.mkApp { drv = audit; };
        };

        checks = {
          inherit gazeta;
          # The package starts, and is ready to serve.
          start =
            pkgs.runCommand "gazeta-start"
              {
                nativeBuildInputs = [ pkgs.curl ];
                __darwinAllowLocalNetworking = true;
              }
              ''
                                # In an empty environment: a container has no programs of its own.
                env --ignore-environment HOME=$TMPDIR GAZETA_DATA_DIR=$TMPDIR/data \
                  GAZETA_LISTEN=127.0.0.1:18473 ${lib.getExe gazeta} & running=$!
                curl --silent --show-error --fail --retry 30 --retry-delay 1 --retry-connrefused \
                  http://127.0.0.1:18473/health/ready
                kill $running
                touch $out
              '';
          fmt = gleamCheck "fmt" "gleam format --check src test dev";
          # Erlang wants CA certificates before any request, even over http.
          test = gleamCheck "test" ''
            export ERL_FLAGS="-public_key cacerts_path '\"${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt\"'"
            gleam test
          '';
        }
        // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          inherit container;
          module = nixos.config.systemd.units."gazeta.service".unit;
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
