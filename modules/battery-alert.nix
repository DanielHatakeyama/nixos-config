{ config, lib, pkgs, ... }:

with lib;

# Low battery warnings as desktop notifications.
#
# A timer runs the check every 30 seconds. It warns once when the charge falls to
# `low`, and again, as a critical notification that stays until dismissed, at
# `critical`. Each level fires once per discharge: plugging in, or charging back
# above the low level, re-arms both. The two share a stack tag, so the critical
# warning replaces the low one instead of piling up beneath it.
#
# Plain sysfs rather than UPower: UPower is a system service this machine does
# not run, and a capacity file is all that is needed.
let
  cfg = config.djh.battery-alert;

  batteryAlert = pkgs.writeShellApplication {
    name = "battery-alert";
    runtimeInputs = [ pkgs.libnotify pkgs.coreutils pkgs.systemd ];
    text = ''
      # The two overrides exist so the logic can be tested against fake files.
      root="''${BATTERY_ALERT_ROOT:-/sys/class/power_supply}"
      state="''${BATTERY_ALERT_STATE:-''${XDG_RUNTIME_DIR:-/tmp}/battery-alert}"

      # The laptop battery only: mice and phones also appear in power_supply.
      bat=""
      for b in "$root"/BAT*; do
        [ -r "$b/capacity" ] && { bat="$b"; break; }
      done
      [ -n "$bat" ] || exit 0

      cap=$(cat "$bat/capacity")
      status=$(cat "$bat/status")

      # Charging, or comfortably recovered: forget the warnings already given.
      if [ "$status" != "Discharging" ] || [ "$cap" -gt $((${toString cfg.low} + 5)) ]; then
        rm -f "$state"
        exit 0
      fi

      level=0
      if [ "$cap" -le ${toString cfg.critical} ]; then
        level=2
      elif [ "$cap" -le ${toString cfg.low} ]; then
        level=1
      fi
      ${optionalString (cfg.hibernateAt != null) ''
      if [ "$cap" -le ${toString cfg.hibernateAt} ]; then
        level=3
      fi
      ''}

      given=0
      [ -r "$state" ] && given=$(cat "$state")
      # Only speak when it has got worse than the last warning.
      [ "$level" -gt "$given" ] || exit 0
      echo "$level" > "$state"

      if [ "$level" -eq 3 ]; then
        # Hibernate only if the machine can: it needs swap and a resume target.
        # Without them this stays a last warning rather than a failed command.
        can=$(busctl call org.freedesktop.login1 /org/freedesktop/login1 \
          org.freedesktop.login1.Manager CanHibernate 2>/dev/null | cut -d'"' -f2 || true)
        if [ "$can" = "yes" ]; then
          notify-send -u critical -a Battery -i battery-empty \
            -h string:x-canonical-private-synchronous:battery -h "int:value:$cap" \
            "Hibernating" "$cap% left. Everything will be here when you plug in and start up."
          sleep 4
          if [ -n "''${BATTERY_ALERT_DRY:-}" ]; then echo "would hibernate"; else systemctl hibernate; fi
        else
          notify-send -u critical -a Battery -i battery-empty \
            -h string:x-canonical-private-synchronous:battery -h "int:value:$cap" \
            "Battery almost empty" "$cap% remaining. The laptop is about to power off."
        fi
      elif [ "$level" -eq 2 ]; then
        notify-send -u critical -a Battery -i battery-empty \
          -h string:x-canonical-private-synchronous:battery -h "int:value:$cap" \
          "Battery critically low" "$cap% remaining. Plug in now."
      else
        notify-send -u normal -a Battery -i battery-low \
          -h string:x-canonical-private-synchronous:battery -h "int:value:$cap" \
          "Battery low" "$cap% remaining."
      fi
    '';
  };
in
{
  options.djh.battery-alert = {
    enable = mkEnableOption "low battery notifications";

    low = mkOption {
      type = types.ints.between 1 99;
      default = 20;
      description = "Charge percentage that triggers the first warning.";
    };

    hibernateAt = mkOption {
      type = types.nullOr (types.ints.between 1 99);
      default = 2;
      description = "Charge percentage at which to hibernate (null to never). Needs swap and resume set up in /etc/nixos; until the machine can hibernate this only gives a last warning.";
    };

    critical = mkOption {
      type = types.ints.between 1 99;
      default = 10;
      description = "Charge percentage that triggers the critical warning.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.critical < cfg.low && (cfg.hibernateAt == null || cfg.hibernateAt < cfg.critical);
        message = "djh.battery-alert: hibernateAt must be below critical, and critical below low";
      }
    ];

    home.packages = [ batteryAlert ];

    systemd.user.services.battery-alert = {
      Unit.Description = "Warn when the battery is low";
      Service = {
        Type = "oneshot";
        ExecStart = "${batteryAlert}/bin/battery-alert";
      };
    };

    systemd.user.timers.battery-alert = {
      Unit.Description = "Check the battery level twice a minute";
      Timer = {
        OnBootSec = "1min";
        OnUnitActiveSec = "30s";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
