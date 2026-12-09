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

# Spelling. Whisper writes spoken letters as "G-R-A-Z-E.", "H O U S E",
# "H.O.U.S.E" or clumps such as "DoGS"; "space" separates words. Such input is
# typed lowercase and joined: "DoGS space IN space H.O.U.S.E" -> "dogs in house".
# It counts as spelling only if every stretch between "space"s is either all
# spelled letters or one single word, and there is a spelled stretch or at
# least two "space"s, so ordinary sentences containing "space" are left alone.
spell() {
  local flat t low out="" seg="" n=0 plain=0 spaces=0 evidence=0 letters
  flat="$(printf '%s' "$text" | sed -E 's/\bspace\b/ space /Ig' | tr ',\n' '  ')"
  local -a parts
  read -ra parts <<< "$flat"

  # Closes the stretch collected since the last "space".
  end_segment() {
    [ "$plain" -eq 0 ] || [ "$n" -eq 1 ] || return 1
    out+="$seg"
    seg="" n=0 plain=0
  }

  for t in "${parts[@]}"; do
    # Drop surrounding punctuation, including the dashes left around "space".
    t="${t#"${t%%[[:alnum:]]*}"}"
    t="${t%"${t##*[[:alnum:]]}"}"
    [ -n "$t" ] || continue
    low="${t,,}"
    if [ "$low" = space ]; then
      end_segment || return 1
      out+=" "
      spaces=$((spaces + 1))
      continue
    fi
    if [[ "$t" =~ ^[[:alnum:]]([-.][[:alnum:]])*$ || "$t" =~ ^[[:alpha:]]*[[:upper:]][[:alpha:]]*[[:upper:]][[:alpha:]]*$ ]]; then
      evidence=1
    elif [[ "$t" =~ ^[[:alpha:]]+$ ]]; then
      plain=1
    else
      return 1
    fi
    letters="${low//[-.]/}"
    seg+="$letters"
    n=$((n + 1))
  done
  end_segment || return 1

  [ "$evidence" -eq 1 ] || [ "$spaces" -ge 2 ] || [ "${text,,}" = space ] || [ "${text,,}" = "space." ] || return 1
  printf '%s' "$out"
}

# "F 5" is the function key, not spelling.
if ! [[ "${text,,}" =~ ^f[\ -]?([1-9]|1[0-2])\.?$ ]] && spelled="$(spell)"; then
  printf '%s' "$spelled"
  exit 0
fi

# Whisper writes combos many ways: "Control-Shift-T.", "Ctrl+Shift+T".
words="$(printf '%s' "$text" | tr '[:upper:]' '[:lower:]' | tr '[:punct:]\n' ' ' |
  sed -E 's/\bpage (up|down)\b/page\1/g; s/\b(back|fact|pack|thanks) +(space|base)\b/backspace/g; s/\bspace bar\b/spacebar/g;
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
    # Aliases are mishearings seen in the voxtype log.
    control | controls | ctrl) mods+=(CTRL); continue ;;
    shift) mods+=(SHIFT); continue ;;
    # Swapped like the physical keys (altwin:swap_alt_win in hyprland.nix).
    alt | halt) mods+=(SUPER); continue ;;
    super | windows | meta) mods+=(ALT); continue ;;
    plus | then) continue ;;
    enter | return | answer | inter) key=Return ;;
    escape | esc) key=Escape ;;
    tab) key=Tab ;;
    backspace | backstage | packspace) key=BackSpace ;;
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
      packs) key=BackSpace ;;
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
