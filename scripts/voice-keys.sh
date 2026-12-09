# voxtype post-processor: reads a transcription on stdin. If ALL of it names
# keys or key combos ("escape", "control shift t", "control c, enter"), press
# them and print nothing; otherwise print the text so voxtype types it.
# Set VOICE_KEYS_DRY_RUN=1 to print the hyprctl calls instead of running them.

text="$(cat)"
text="${text#"${text%%[![:space:]]*}"}"
text="${text%"${text##*[![:space:]]}"}"

type_it() {
  printf '%s' "$text"
  exit 0
}

# Whisper writes combos many ways: "Control-Shift-T.", "Ctrl+Shift+T".
words="$(printf '%s' "$text" | tr '[:upper:]' '[:lower:]' | tr '[:punct:]\n' ' ' |
  sed -E 's/\bpage (up|down)\b/page\1/g; s/\bback space\b/backspace/g; s/\bspace bar\b/spacebar/g;
    s/\b(up|down|left|right) arrow\b/\1arrow/g; s/\barrow (up|down|left|right)\b/\1arrow/g;
    s/\bf ([0-9]{1,2})\b/f\1/g')"
read -ra tokens <<< "$words"
[ "${#tokens[@]}" -gt 0 ] || type_it

mods=()   # modifiers waiting for a key
combos=() # "MODS,Key"

join_mods() { local IFS=' '; printf '%s' "$*"; }

for t in "${tokens[@]}"; do
  key=""
  # Keys that are pressed even when said on their own.
  case "$t" in
    control | ctrl) mods+=(CTRL); continue ;;
    shift) mods+=(SHIFT); continue ;;
    alt) mods+=(ALT); continue ;;
    super | windows | meta) mods+=(SUPER); continue ;;
    plus | then) continue ;;
    enter | return) key=Return ;;
    escape | esc) key=Escape ;;
    tab) key=Tab ;;
    backspace) key=BackSpace ;;
    delete) key=Delete ;;
    spacebar) key=space ;;
    uparrow) key=Up ;;
    downarrow) key=Down ;;
    leftarrow) key=Left ;;
    rightarrow) key=Right ;;
    pageup) key=Prior ;;
    pagedown) key=Next ;;
    f[1-9] | f1[0-2]) key="F${t#f}" ;;
  esac

  # Ordinary words that only count as keys after a modifier.
  if [ -z "$key" ] && [ "${#mods[@]}" -gt 0 ]; then
    case "$t" in
      [a-z0-9]) key="$t" ;;
      space) key=space ;;
      up) key=Up ;;
      down) key=Down ;;
      left) key=Left ;;
      right) key=Right ;;
      home) key=Home ;;
      end) key=End ;;
      # How whisper tends to spell a spoken letter.
      be | bee) key=b ;;
      see | sea) key=c ;;
      tea | tee) key=t ;;
      you) key=u ;;
      are) key=r ;;
      why) key=y ;;
      zero) key=0 ;;
      one) key=1 ;;
      two) key=2 ;;
      three) key=3 ;;
      four) key=4 ;;
      five) key=5 ;;
      six) key=6 ;;
      seven) key=7 ;;
      eight) key=8 ;;
      nine) key=9 ;;
    esac
  fi

  [ -n "$key" ] || type_it
  combos+=("$(join_mods "${mods[@]}"),$key")
  mods=()
done

# Modifiers with no key after them are tapped themselves.
if [ "${#mods[@]}" -gt 0 ]; then
  last="${mods[-1]}"
  unset 'mods[-1]'
  case "$last" in
    CTRL) key=Control_L ;;
    SHIFT) key=Shift_L ;;
    ALT) key=Alt_L ;;
    SUPER) key=Super_L ;;
  esac
  combos+=("$(join_mods "${mods[@]}"),$key")
fi

[ "${#combos[@]}" -gt 0 ] || type_it

run() {
  if [ -n "${VOICE_KEYS_DRY_RUN:-}" ]; then
    printf 'hyprctl'
    printf ' [%s]' "$@"
    printf '\n'
  else
    hyprctl "$@" > /dev/null
  fi
}

binds="$(hyprctl binds -j)"

for combo in "${combos[@]}"; do
  m="${combo%,*}"
  key="${combo##*,}"
  mask=0
  for x in $m; do
    case "$x" in
      SHIFT) mask=$((mask | 1)) ;;
      CTRL) mask=$((mask | 4)) ;;
      ALT) mask=$((mask | 8)) ;;
      SUPER) mask=$((mask | 64)) ;;
    esac
  done

  # A synthetic shortcut goes straight to the window and never triggers
  # Hyprland's own binds, so run a matching bind's action directly.
  matched=""
  if [ "$mask" -ne 0 ]; then
    matched="$(printf '%s' "$binds" | jq -r --argjson mask "$mask" --arg key "$key" '
      .[] | select(.submap == "" and .modmask == $mask and (.release | not) and (.mouse | not)
        and (.key | ascii_downcase) == ($key | ascii_downcase))
      | [.dispatcher, .arg] | @tsv')"
  fi

  if [ -n "$matched" ]; then
    while IFS=$'\t' read -r dispatcher arg; do
      run dispatch "$dispatcher" "$arg"
    done <<< "$matched"
  else
    run dispatch sendshortcut "$m, $key, activewindow"
  fi
done
