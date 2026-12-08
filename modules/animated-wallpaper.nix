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
        ExecStart = ''${pkgs.mpvpaper}/bin/mpvpaper --auto-pause -o "no-audio quiet loop-file=inf panscan=1.0 glsl-shaders=${../shaders/wallpaper.glsl}" "*" ${video}'';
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
