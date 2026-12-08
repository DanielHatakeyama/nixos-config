{ config, lib, pkgs, ... }:

with lib;

# An optional animated version of the desktop wallpaper: mpvpaper loops a still
# video of the image and a GLSL shader moves it. It draws over hyprpaper, so
# turning it off just reveals the static wallpaper again.
let
  cfg = config.djh.animated-wallpaper;
  flag = "${config.xdg.stateHome}/animated-wallpaper-enabled";
  systemctl = "${pkgs.systemd}/bin/systemctl --user";

  # Scaled to the laptop panel so the shader does not process unused pixels.
  # The frames are identical, so decoding costs next to nothing.
  video = pkgs.runCommand "wallpaper-loop.mkv" { nativeBuildInputs = [ pkgs.ffmpeg-headless ]; } ''
    ffmpeg -loop 1 -framerate 24 -i ${../wallpapers/landscape.png} -t 10 \
      -vf "scale=1920:1200:force_original_aspect_ratio=increase,crop=1920:1200" \
      -c:v libx264 -preset veryfast -crf 12 -pix_fmt yuv444p $out
  '';

  # Which parts of the frame are sky (red), water (green) and starry space (blue), appended to the
  # shader as a texture. Soft edges keep the motion from ending in a seam.
  shader = pkgs.runCommand "wallpaper.glsl" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
    layer() {
      magick -size 1920x1200 xc:black -fill white -draw "$1" -blur 0x"$2" -resize 480x300! -depth 8 "$3"
    }
    layer "polygon 0,0 1920,0 1920,730 1800,795 1700,830 1500,885 1150,955 768,975 0,965" 14 sky.png
    layer "polygon 1240,1200 1310,1130 1460,1100 1630,1045 1810,1025 1920,1030 1920,1200
           polygon 1085,1150 1310,1045 1510,972 1635,915 1835,915 1785,950 1660,1000 1535,1000 1360,1075 1185,1150" 6 water.png
    layer "polygon 0,0 1150,0 1150,480 900,730 720,760 420,520 420,260 0,300\
           polygon 1375,320 1495,320 1510,650 1395,610" 30 space.png
    {
      cat ${../shaders/wallpaper.glsl}
      printf "//!TEXTURE SCENE\n//!SIZE 480 300\n//!FORMAT rgba8\n//!FILTER LINEAR\n"
      magick sky.png water.png space.png -combine -depth 8 rgba:- | od -An -v -tx1 | tr -d " \n"
      echo
    } > $out
  '';

  toggle = pkgs.writeShellScript "animated-wallpaper-toggle" ''
    if [ -e ${flag} ]; then
      ${pkgs.coreutils}/bin/rm ${flag}
      ${systemctl} stop animated-wallpaper
    else
      ${pkgs.coreutils}/bin/mkdir -p ${config.xdg.stateHome}
      ${pkgs.coreutils}/bin/touch ${flag}
      ${systemctl} start animated-wallpaper
    fi
    ${pkgs.procps}/bin/pkill -RTMIN+8 waybar
  '';

  status = pkgs.writeShellScript "animated-wallpaper-status" ''
    if [ -e ${flag} ]; then
      echo '{"text": "󰸉", "class": "on", "tooltip": "Animated wallpaper: on"}'
    else
      echo '{"text": "󰸉", "class": "off", "tooltip": "Animated wallpaper: off"}'
    fi
  '';
in
{
  options.djh.animated-wallpaper.enable = mkEnableOption "shader-animated wallpaper with a waybar toggle";

  config = mkIf cfg.enable {
    systemd.user.services.animated-wallpaper = {
      Unit = {
        Description = "Shader-animated wallpaper";
        After = [ "graphical-session.target" "hyprpaper.service" ];
        PartOf = [ "graphical-session.target" ];
        # The toggle's state, so the choice survives logins and switches.
        ConditionPathExists = flag;
      };
      Service = {
        ExecStart = ''${pkgs.mpvpaper}/bin/mpvpaper --auto-pause -o "no-audio quiet loop-file=inf panscan=1.0 glsl-shaders=${shader}" "*" ${video}'';
        Restart = "on-failure";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    programs.waybar.settings.mainBar."custom/wallpaper" = {
      exec = "${status}";
      return-type = "json";
      interval = "once";
      signal = 8;
      on-click = "${toggle}";
    };
  };
}
