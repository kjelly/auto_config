if not contains -- "$HOME/.local/bin" $PATH
    set -gx PATH "$HOME/.local/bin" $PATH
end

if test -x "$HOME/.local/bin/asdf"
    set -l asdf_shims "$HOME/.asdf/shims"
    if set -q ASDF_DATA_DIR; and test -n "$ASDF_DATA_DIR"
        set asdf_shims "$ASDF_DATA_DIR/shims"
    end
    if not contains -- "$asdf_shims" $PATH
        set -gx PATH "$asdf_shims" $PATH
    end
end

if test -x "$HOME/.local/bin/mise"
    if not set -q MISE_GO_SET_GOBIN
        set -gx MISE_GO_SET_GOBIN false
    end
    "$HOME/.local/bin/mise" activate fish | source
end
