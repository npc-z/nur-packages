{ lib
, stdenv
, rustPlatform
, fetchFromGitHub
, pkg-config
, makeDesktopItem
, copyDesktopItems
, makeWrapper
, sqlite
, zstd
, oniguruma
, speechd
, alsa-lib
, fontconfig
, freetype
, libx11
, libxcb
, libxcursor
, libxi
, libxrandr
, libxkbcommon
, dbus
, wayland
, vulkan-loader
}:

let
  versionData = lib.importJSON ./hashes.json;

  # winit, wgpu, glutin and fontique reach for these with dlopen, so nothing
  # links them and they need a search path at run time.
  dlopenedLibs = [
    fontconfig # fontique
    freetype
    libx11
    libxcb
    libxcursor
    libxi
    libxrandr
    libxkbcommon # winit
    dbus
    wayland
    vulkan-loader # wgpu
  ];
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "mareader";
  version = versionData.version;
  __structuredAttrs = true;
  strictDeps = true;

  src = fetchFromGitHub {
    owner = "codewiththiha";
    repo = "mareader";
    tag = "v${finalAttrs.version}";
    hash = versionData.srcHash;
  };

  cargoDeps = rustPlatform.fetchCargoVendor {
    inherit (finalAttrs) pname version src;
    hash = versionData.cargoDepsHash;
  };

  cargoBuildFlags = [
    "-p"
    "mareader"
    "-p"
    "mareader-cli"
  ];

  nativeBuildInputs = [
    pkg-config
    rustPlatform.bindgenHook # speech-dispatcher-sys binds libspeechd headers
    copyDesktopItems
    makeWrapper
  ];

  buildInputs = [
    sqlite
    zstd # parquet and the cefr crate pull in zstd-sys, which links the C library
    oniguruma # nlprule's sentence splitter, through onig_sys
    speechd # the system voices, through libspeechd
    alsa-lib # cpal
  ]
  ++ dlopenedLibs;

  postPatch = ''
    # rust-toolchain.toml asks rustup for a toolchain and a wasm target; the
    # build uses the nixpkgs rustc, which is already that version.
    rm rust-toolchain.toml

    # ai-pool's crate docs include its README; a git dependency vendored by
    # Nix carries no README, while the crates.io release ships one.
    # FIXME: drop this block once mareader is updated to 0.1.0, where
    # ai-pool comes from crates.io with a README and needs no patch.
    aiPoolLib=$(find "$cargoDepsCopy" -path '*/ai-pool-*/src/lib.rs' -print -quit)
    if [ -n "$aiPoolLib" ] && [ ! -f "$(dirname "$aiPoolLib")/../README.md" ]; then
      substituteInPlace "$aiPoolLib" \
        --replace-fail '#![doc = include_str!("../../../README.md")]' ""
    fi
  '';

  postInstall = ''
    install -Dm644 apps/mareader/icons/128x128.png \
      $out/share/icons/hicolor/128x128/apps/mareader.png
    install -Dm644 apps/mareader/icons/32x32.png \
      $out/share/icons/hicolor/32x32/apps/mareader.png
  '';

  # Upstream's tests are UI tests: they drive a real wgpu surface through
  # egui_kittest and read fixture book files off the checkout.
  doCheck = false;

  # The dlopened libraries never land in the ELF, so neither the automatic
  # RUNPATH nor nix's patching covers them.
  postFixup = ''
    wrapProgram $out/bin/mareader \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopenedLibs}
  '';

  desktopItems = [
    (makeDesktopItem {
      name = "mareader";
      desktopName = "Mareader";
      comment = "Reader for PDFs and EPUBs";
      exec = "mareader %F";
      icon = "mareader";
      categories = [
        "Office"
        "Viewer"
      ];
      mimeTypes = [
        "application/pdf"
        "application/epub+zip"
        "text/plain"
        "text/markdown"
      ];
      startupWMClass = "mareader";
    })
  ];

  passthru.updateScript = ./update.sh;

  meta = with lib; {
    description = "Reader for PDFs and EPUBs, with a four-pane workspace, notes and read-aloud";
    homepage = "https://mareader.vercel.app";
    downloadPage = "https://github.com/codewiththiha/mareader";
    changelog = "https://github.com/codewiththiha/mareader/releases/tag/v${finalAttrs.version}";
    license = licenses.mit;
    platforms = platforms.linux;
    maintainers = with maintainers; [ ];
    mainProgram = "mareader";
  };
})
