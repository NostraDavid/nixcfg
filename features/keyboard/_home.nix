# Home Manager keyboard configuration.
{
  config,
  lib,
  ...
}: {
  options.nixcfg.keyboard.winSpaceLayoutSwitch = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Allow Win+Space to switch layouts through XKB in Plasma.";
  };

  config.xdg.configFile."kxkbrc".text = ''
    [Layout]
    Use=true
    LayoutList=us,runic
    Layout=us
    VariantList=,basic
    Options=caps:f13,lv3:ralt_switch_multikey,compose:ralt,compose:rctrl,mod_led:compose${lib.optionalString config.nixcfg.keyboard.winSpaceLayoutSwitch ",grp:win_space_toggle"}
  '';
}
