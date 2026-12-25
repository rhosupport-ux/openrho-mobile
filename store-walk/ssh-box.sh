#!/bin/bash
# ssh-box.sh up|again|cut|other: a small server on this runner, port 2222: sshd and tmux with a stand-in program.
# again: same key after a stop. cut: every line broken. other: another host key, as if someone else answered.
B=$HOME/ssh-box; H=$(cd "$(dirname "$0")" && pwd)
serve(){ sudo mkdir -p /run/sshd; sudo /usr/sbin/sshd -f /dev/null -p 2222 -h $1 -o AuthorizedKeysFile=.ssh/authorized_keys -o PasswordAuthentication=no -o UsePAM=yes -o StrictModes=no -o PidFile=$B/pid -E $B/log; }
stop(){ [ -s $B/pid ] && sudo kill $(cat $B/pid); for p in $(pgrep -f "^sshd: $USER"); do sudo kill $p; done; sleep 1; }
case "$1" in
up) mkdir -p $B; command -v tmux > /dev/null && [ -x /usr/sbin/sshd ] || { sudo apt-get update -qq; sudo apt-get install -y -qq tmux openssh-server; } > $B/apt 2>&1
  ssh-keygen -q -t ed25519 -N '' -f $B/one; ssh-keygen -q -t ed25519 -N '' -f $B/two; sudo chown root $B/one $B/two; rm -f ~/.ssh/authorized_keys
  cp /bin/bash $B/shopfix; tmux -u new-session -d -s shop -n prices -x 100 -y 40 "$B/shopfix $H/asker.sh"; tmux -u new-session -d -s logs -n night -x 100 -y 40
  serve $B/one; ssh-keygen -lf $B/one.pub | cut -d' ' -f2;;
cut) for p in $(pgrep -f "^sshd: $USER"); do sudo kill $p; done;;
stop) stop;;
again) serve $B/one;;
other) stop; serve $B/two; ssh-keygen -lf $B/two.pub | cut -d' ' -f2;;
esac
