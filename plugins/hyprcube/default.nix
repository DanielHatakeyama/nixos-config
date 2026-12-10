{ lib, hyprlandPlugins, cmake, pkg-config, pipewire, fetchurl, durationMs ? 1400, depth ? 1.6, fallbackAnimation ? "workspaces, 1, 4, default, slide" }:

let
  # The "stone sliding" meme sound effect, pinned by hash.
  stoneSound = fetchurl {
    name = "moving-stone.mp3";
    url = "https://quicksounds.com/uploads/tracks/2091267320_2091435668_1845083953.mp3";
    hash = "sha256-RVV8ZU6Pw/udRu2uORyFsCMLAZw5rKky6Ir9jCgyF9I=";
  };
in
hyprlandPlugins.mkHyprlandPlugin {
  pluginName = "hyprcube";
  version = "0.1";
  src = ./.;

  nativeBuildInputs = [ cmake pkg-config ];

  cmakeFlags = [
    (lib.cmakeFeature "CUBE_DURATION_MS" (toString durationMs))
    (lib.cmakeFeature "CUBE_DEPTH" (toString depth))
    (lib.cmakeFeature "CUBE_PLAYER" "${pipewire}/bin/pw-play")
    (lib.cmakeFeature "CUBE_SOUND" "${stoneSound}")
    # No spaces: cmakeFlags is split on whitespace, which used to cut this
    # value off after its first comma and left the fallback an invalid keyword.
    # Hyprland ignores whitespace around the commas.
    (lib.cmakeFeature "CUBE_FALLBACK_ANIMATION" (lib.replaceStrings [ " " ] [ "" ] fallbackAnimation))
  ];

  meta = {
    description = "PowerPoint-style 3D cube workspace transition for Hyprland";
    platforms = lib.platforms.linux;
  };
}
