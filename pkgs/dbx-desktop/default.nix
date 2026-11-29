{ lib
, stdenv
, fetchFromGitHub
, fetchPnpmDeps
, pnpmConfigHook
, nodejs_22
, pnpm_10
, rustPlatform
, pkg-config
, perl
, jq
, cargo-tauri
, desktop-file-utils
, copyDesktopItems
, imagemagick
, wrapGAppsHook3
, makeDesktopItem
, openssl
, webkitgtk_4_1
, gtk3
, libappindicator-gtk3
, libayatana-appindicator
, librsvg
, glib
, glib-networking
, dbus
, at-spi2-atk
, atkmm
, cairo
, gdk-pixbuf
, harfbuzz
, pango
, xdotool
, libx11
, libxext
, libxfixes
}:

let
  versionData = lib.importJSON ./hashes.json;
in
stdenv.mkDerivation (finalAttrs: {
  pname = "dbx-desktop";
  version = versionData.version;

  src = fetchFromGitHub {
    owner = "t8y2";
    repo = "dbx";
    rev = "v${finalAttrs.version}";
    hash = versionData.srcHash;
  };

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    # Pin the fetcher to the build's pnpm; fetchPnpmDeps defaults to pkgs.pnpm.
    # pnpm 11 ignores `pnpm.overrides` in package.json, so dbx's pnpm@10
    # lockfile fails the frozen install with ERR_PNPM_LOCKFILE_CONFIG_MISMATCH.
    pnpm = pnpm_10;
    # nixpkgs supports fetcher versions 3-5; 4 works with pnpm 10.
    fetcherVersion = 4;
    hash = versionData.pnpmDepsHash;
  };

  cargoDeps = rustPlatform.fetchCargoVendor {
    inherit (finalAttrs) pname version src;
    hash = versionData.cargoDepsHash;
  };

  # nixpkgs 26.11's cargoSetupHook exports AWS_LC_SYS_USE_SYSTEM=1 (plus the
  # pkg-config switches for sqlite, zstd, libgit2, …) to prefer Nixpkgs' C
  # libraries. This derivation drives the hook directly and supplies no
  # crate-specific inputs, so aws-lc-sys aborts looking for an AWS-LC that was
  # never provided. Build the vendored sources, which is what the pinned
  # Cargo.lock and dbx's LIBSQLITE3_FLAGS expect.
  dontCargoUseSystemLibs = true;

  nativeBuildInputs = [
    rustPlatform.rust.cargo
    rustPlatform.rust.rustc
    rustPlatform.cargoSetupHook
    nodejs_22
    pnpm_10
    pnpmConfigHook
    pkg-config
    perl
    jq
    cargo-tauri
    desktop-file-utils
    copyDesktopItems
    imagemagick
    wrapGAppsHook3
  ];

  desktopItem = makeDesktopItem {
    name = "dbx";
    type = "Application";
    exec = "dbx-desktop %u";
    icon = "dbx";
    desktopName = "DBX";
    genericName = "Database Management Tool";
    comment = "Open-source database management tool for 70+ databases";
    categories = [ "Development" "Database" ];
    keywords = [
      "database"
      "sql"
      "client"
      "mysql"
      "postgresql"
      "mongodb"
      "redis"
    ];
    startupWMClass = "DBX";
    terminal = false;
    mimeTypes = [ "application/sql" "x-scheme-handler/dbx" ];
  };

  buildInputs = [
    openssl
    openssl.dev
    webkitgtk_4_1
    gtk3
    libappindicator-gtk3
    libayatana-appindicator
    librsvg
    glib
    glib-networking
    dbus
    at-spi2-atk
    atkmm
    cairo
    gdk-pixbuf
    harfbuzz
    pango
    xdotool
    libx11
    libxext
    libxfixes
  ];

  PKG_CONFIG_PATH = lib.makeSearchPath "lib/pkgconfig" [
    openssl.dev
    webkitgtk_4_1.dev
    gtk3.dev
    glib.dev
    cairo.dev
    gdk-pixbuf.dev
    harfbuzz.dev
    pango.dev
    at-spi2-atk.dev
  ];
  OPENSSL_DIR = "${openssl.dev}";
  OPENSSL_LIB_DIR = "${openssl.out}/lib";
  OPENSSL_INCLUDE_DIR = "${openssl.dev}/include";

  TAURI_SKIP_DEVSERVER_CHECK = "true";

  # libappindicator-sys dlopen()s its library at runtime, and dlopen() ignores
  # the binary's RPATH. Put the store paths on LD_LIBRARY_PATH via
  # `gappsWrapperArgs`; wrapGAppsHook3 reads that in preFixup.
  preFixup = ''
    gappsWrapperArgs+=(
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath [ webkitgtk_4_1 gtk3 libappindicator-gtk3 libayatana-appindicator librsvg glib glib-networking dbus at-spi2-atk atkmm cairo gdk-pixbuf harfbuzz pango xdotool libx11 libxext libxfixes ]}"
    )
  '';

  preConfigure = ''
    export HOME=$TMPDIR
    # Drop `packageManager`: pnpm enforces it via corepack, which needs network.
    # `jq del` avoids the trailing comma a line-based sed leaves.
    if [ -f package.json ]; then
      jq 'del(.packageManager)' package.json > package.json.tmp \
        && mv package.json.tmp package.json
    fi
  '';

  buildPhase = ''
    runHook preBuild

    # `tauri build --no-bundle` runs the frontend build and embeds dist/ in the
    # binary. A bare `cargo build` skips asset embedding, so `__TAURI_INTERNALS__`
    # is never injected and the UI falls back to HTTP mode.
    cargo tauri build --no-bundle

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin
    # Upstream's `dbx` would collide with the `dbx` executable from
    # `@dbx-app/cli`.
    cp target/release/dbx $out/bin/dbx-desktop

    if [ -d src-tauri/icons ]; then
      for size in 32 128; do
        if [ -f "src-tauri/icons/''${size}x''${size}.png" ]; then
          mkdir -p "$out/share/icons/hicolor/''${size}x''${size}/apps"
          cp "src-tauri/icons/''${size}x''${size}.png" \
            "$out/share/icons/hicolor/''${size}x''${size}/apps/dbx.png"
        fi
      done

      # Tauri's 128x128@2x icon is installed as 256x256.
      if [ -f "src-tauri/icons/128x128@2x.png" ]; then
        mkdir -p "$out/share/icons/hicolor/256x256/apps"
        cp "src-tauri/icons/128x128@2x.png" \
          "$out/share/icons/hicolor/256x256/apps/dbx.png"
      fi

      # Generate the sizes Tauri does not ship.
      for size in 16 48 64; do
        mkdir -p "$out/share/icons/hicolor/''${size}x''${size}/apps"
        if [ "$size" -le 32 ] && [ -f "src-tauri/icons/32x32.png" ]; then
          src="src-tauri/icons/32x32.png"
        elif [ -f "src-tauri/icons/128x128.png" ]; then
          src="src-tauri/icons/128x128.png"
        else
          continue
        fi
        magick "$src" -resize "''${size}x''${size}" \
          "$out/share/icons/hicolor/''${size}x''${size}/apps/dbx.png"
      done

      # Full-size fallback for Tauri's default_window_icon() and the taskbar.
      if [ -f "src-tauri/icons/icon.png" ]; then
        mkdir -p "$out/share/icons/hicolor/512x512/apps"
        cp "src-tauri/icons/icon.png" \
          "$out/share/icons/hicolor/512x512/apps/dbx.png"
      fi
    fi

    mkdir -p $out/share/applications
    cp ${finalAttrs.desktopItem}/share/applications/dbx.desktop \
      $out/share/applications/dbx.desktop
    ${desktop-file-utils}/bin/desktop-file-validate \
      $out/share/applications/dbx.desktop

    runHook postInstall
  '';

  passthru.updateScript = ./update.sh;

  meta = with lib; {
    description = "DBX desktop — open-source database management tool (Tauri 2)";
    longDescription = ''
      DBX is a lightweight (~15 MB) database management tool supporting 70+
      databases. Built with Tauri 2, Vue 3, and Rust. No Java, no Chromium.
    '';
    license = licenses.asl20;
    homepage = "https://github.com/t8y2/dbx";
    changelog = "https://github.com/t8y2/dbx/releases/tag/v${finalAttrs.version}";
    maintainers = with maintainers; [ ];
    platforms = platforms.linux;
    mainProgram = "dbx-desktop";
  } // {
    # Absolute path so home-manager and `nix profile` can register it.
    desktopFile = "${placeholder "out"}/share/applications/dbx.desktop";
  };
})
