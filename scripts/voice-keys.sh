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
# Mishearings that swallow the modifier; matched only as the whole recording.
if [[ "$words" =~ ^\ *(otf|oh\ +tiff|altf)\ *$ ]]; then words="alt f"; fi
read -ra tokens <<< "$words"
[ "${#tokens[@]}" -eq 0 ] || [ "${tokens[-1]}" != plus ] || tokens[-1]=endplus
[ "$text" != "." ] || tokens=(period)
[ "${#tokens[@]}" -gt 0 ] || type_it

# Vim-style counts: "three control backspace" (also "... times three").
# "period", "dot" or "repeat" presses the previous key command again.
last_file="${XDG_RUNTIME_DIR:-/tmp}/voice-keys.last"
count=""  # repeat count waiting for its command
times=0   # just heard "times" after a command
size=0    # how many entries the last command added
repeated=0

number() {
  case "$1" in
    [1-9] | [1-4][0-9] | 50) echo "$1" ;;
    one) echo 1 ;;
    two) echo 2 ;;
    three) echo 3 ;;
    four) echo 4 ;;
    five) echo 5 ;;
    six) echo 6 ;;
    seven) echo 7 ;;
    eight) echo 8 ;;
    nine) echo 9 ;;
    ten) echo 10 ;;
    *) return 1 ;;
  esac
}

# add COUNT COMBO...
add() {
  local n="$1" i
  shift
  for ((i = 0; i < n; i++)); do combos+=("$@"); done
}

mods=()   # modifiers waiting for a key
combos=() # "MODS,Key"

join_mods() { local IFS=' '; printf '%s' "$*"; }

for t in "${tokens[@]}"; do
  key=""
  case "$t" in
    period | dot | repeat)
      [ "${#mods[@]}" -eq 0 ] && [ -s "$last_file" ] || type_it
      mapfile -t previous < "$last_file"
      add "${count:-1}" "${previous[@]}"
      count="" size="${#previous[@]}" repeated=1
      continue
      ;;
  esac
  if [ "${#mods[@]}" -eq 0 ]; then
    if [ "$t" = times ]; then
      # "three times X" already has its count; "X times three" gets one next.
      [ -n "$count" ] && continue
      [ "$size" -gt 0 ] || type_it
      times=1
      continue
    fi
    if n="$(number "$t")"; then
      if [ "$times" -eq 1 ]; then
        add $((n - 1)) "${combos[@]: -$size}"
        times=0 size=0
      else
        count="$n"
      fi
      continue
    fi
    [ "$times" -eq 0 ] || type_it
  fi

  # "control plus" / "control minus" zoom: Ctrl+Shift+= and Ctrl+Shift+-.
  # "plus" anywhere but the end is only a joiner ("control plus t").
  if [[ " ${mods[*]} " == *" CTRL "* && ("$t" == endplus || "$t" == minus || "$t" == dash) ]]; then
    [[ " ${mods[*]} " == *" SHIFT "* ]] || mods+=(SHIFT)
    if [ "$t" = endplus ]; then key=equal; else key=minus; fi
    add "${count:-1}" "$(join_mods "${mods[@]}"),$key"
    count="" size=1
    mods=()
    continue
  fi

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
  add "${count:-1}" "$(join_mods "${mods[@]}"),$key"
  count="" size=1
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
  add "${count:-1}" "$(join_mods "${mods[@]}"),$key"
  count=""
fi

# A number or "times" left over means this was not a command.
[ -z "$count" ] && [ "$times" -eq 0 ] && [ "${#combos[@]}" -gt 0 ] || type_it
[ "${#combos[@]}" -le 100 ] || type_it
[ "$repeated" -eq 1 ] || printf '%s\n' "${combos[@]}" > "$last_file"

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
