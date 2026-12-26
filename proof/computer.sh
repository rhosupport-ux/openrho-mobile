#!/bin/bash
# computer.sh: the released OpenRho CLI, installed as a customer does, serving one folder on this runner only. Prints no password.
set -eu
curl -fsSL https://rhobear.ai/install | sh -s -- --no-modify-path
rho="$HOME/.rhobear/bin/rho"; "$rho" --version
work="$HOME/proof-work"; mkdir -p "$work" "$HOME/.config/opencode"
printf 'Harbor Roofing: 11,900 dollars, 3 days\nTidepool Roofing: 9,400 dollars, 4 days\n' > "$work/quotes.txt"
(cd "$work" && git init -q && git -c user.name=a -c user.email=a@b.c add -A && git -c user.name=a -c user.email=a@b.c commit -qm start)
list=$(cd "$work" && timeout 120 "$rho" models 2>&1 || true); echo "$list" | grep -i free | head -12 || echo "$list" | head -20
model=${PROOF_MODEL:-$(echo "$list" | grep -E '^opencode/[^ ]*free' | grep -vi deepseek | head -1)}
[ -n "$model" ] || model=$(echo "$list" | grep -E '^opencode/' | grep -i free | head -1)
[ -n "$model" ] || { echo "FAIL no free model without a key"; exit 1; }
echo "MODEL $model"
printf '{"$schema":"https://opencode.ai/config.json","model":"%s","permission":{"bash":"ask","edit":"ask"}}\n' "$model" > "$HOME/.config/opencode/opencode.json"
pw=$(openssl rand -hex 16); echo "::add-mask::$pw"
(cd "$work" && OPENCODE_PASSWORD="$pw" nohup "$rho" serve --hostname 127.0.0.1 --port 4917 > "$HOME/serve.log" 2>&1 &)
for _ in $(seq 30); do curl -fs -u "opencode:$pw" http://127.0.0.1:4917/api/info >/dev/null && break; sleep 2; done
curl -fs -u "opencode:$pw" http://127.0.0.1:4917/api/info | head -c 200; echo
{ echo "PROOF_PASSWORD=$pw"; echo "PROOF_MODEL_USED=$model"; echo "PROOF_WORK=$work"; } >> "$GITHUB_ENV"
