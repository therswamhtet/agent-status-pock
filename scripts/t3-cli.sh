find_t3_cli() {
    local candidate
    if command -v t3 2>/dev/null; then
        return
    fi
    for candidate in "$HOME/.local/bin/t3" "$HOME/bin/t3" /opt/homebrew/bin/t3 /usr/local/bin/t3; do
        if [[ -x "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return
        fi
    done
    return 1
}

revoke_t3_session() {
    local cli
    if ! cli="$(find_t3_cli)" || ! "$cli" auth session revoke "$1" >/dev/null 2>&1; then
        echo "Could not revoke the previous Agent Stack session. Revoke it in T3 Code." >&2
    fi
}
