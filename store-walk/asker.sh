#!/bin/bash
# Stand-in: a program that needs the person, rings, and takes the answer.
while :; do
  printf '\e[2J\e[H\e[1mUpdate of the shop\e[0m\n\nI read 14 files. Two prices are wrong:\n\n  \e[31m- Mug       4,90\e[0m\n  \e[32m+ Mug       5,90\e[0m\n  \e[31m- Teapot   19,00\e[0m\n  \e[32m+ Teapot   21,00\e[0m\n\nMay I change them? \e[1m[y/n]\e[0m \a'
  read -r a
  case "$a" in y*) printf '\n\e[32mDone.\e[0m Both prices are changed.\n';; *) printf '\nLeft as they were. You wrote: %s\n' "$a";; esac
  printf '\nEnter asks again. '; read -r _
done
