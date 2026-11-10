#!/usr/bin/env nu

# Nushell script: Auto-configure k9s transparent skin for Dual-Screen (Monitor Dark / E-ink White)
def main [--config-dir: path] {
    let root = (if $config_dir == null {
        $env.XDG_CONFIG_HOME? | default ($env.HOME | path join ".config") | path join "k9s"
    } else { $config_dir | path expand })
    let skins_dir = ($root | path join "skins")
    let config_file = ($root | path join "config.yaml")

    let config = (if ($config_file | path exists) { open $config_file } else { {} })
    let updated = ($config | upsert k9s.ui.skin "transparent")

    mkdir $skins_dir

    let skin = {
      k9s: {
        body: { fgColor: "default", bgColor: "default", logoColor: "blue" }
        prompt: { fgColor: "default", bgColor: "default", suggestColor: "orange" }
        info: { fgColor: "magenta", sectionColor: "default" }
        help: { fgColor: "default", bgColor: "default", keyColor: "magenta", numKeyColor: "blue", sectionColor: "green" }
        dialog: {
          fgColor: "default", bgColor: "default"
          buttonFgColor: "default", buttonBgColor: "magenta"
          buttonFocusFgColor: "white", buttonFocusBgColor: "cyan"
          labelFgColor: "orange", fieldFgColor: "default"
        }
        frame: {
          border: { fgColor: "gray", focusColor: "blue", bgColor: "default" }
          menu: { fgColor: "default", keyColor: "magenta", numKeyColor: "magenta" }
          crumbs: { fgColor: "default", bgColor: "default", activeColor: "blue" }
          status: {
            newColor: "cyan", modifyColor: "blue", addColor: "green"
            errorColor: "red", highlightColor: "orange", killColor: "gray", completedColor: "gray"
          }
          title: { fgColor: "default", bgColor: "default", highlightColor: "orange", counterColor: "blue", filterColor: "magenta" }
        }
        views: {
          charts: { bgColor: "default", defaultDialColors: ["blue", "red"], defaultChartColors: ["blue", "red"] }
          table: {
            fgColor: "default", bgColor: "default"
            cursorFgColor: "white", cursorBgColor: "blue", markColor: "orange"
            header: { fgColor: "default", bgColor: "default", sorterColor: "cyan" }
          }
          xray: { fgColor: "default", bgColor: "default", cursorColor: "blue", graphicColor: "blue", showIcons: false }
          yaml: { keyColor: "magenta", colonColor: "blue", valueColor: "default" }
          logs: {
            fgColor: "default", bgColor: "default"
            indicator: { fgColor: "default", bgColor: "default", toggleOnColor: "magenta", toggleOffColor: "blue" }
          }
        }
      }
    }

    let skin_file = ($skins_dir | path join "transparent.yaml")
    $skin | to yaml | save -f $skin_file

    $updated | to yaml | save -f $config_file

    print "Successfully configured k9s for Dual-Screen (Monitor Dark / E-ink White)!"
}
