# Each project's own program configuration.  compose.yaml mounts this as
# Login shells read this file. In /projects/NAME, programs that follow
# XDG store their configuration, data, state and cache in the project's
# .xdg directory, which survives the nightly recreate. This separates
# defaults, not access. Read-only and draft Bash calls skip login files.
case $PWD/ in
  /projects/?*/*)
    xdg=${PWD#/projects/}
    xdg=/projects/${xdg%%/*}/.xdg
    export XDG_CONFIG_HOME="$xdg/config" XDG_DATA_HOME="$xdg/share" \
           XDG_STATE_HOME="$xdg/state" XDG_CACHE_HOME="$xdg/cache"
    unset xdg ;;
esac
