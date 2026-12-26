#!/bin/bash
# gh.sh compile|new|pictures|walk|all: the parts of one round on a Mac. Prints no key.
cd "$GITHUB_WORKSPACE"; top=$PWD; mkdir -p out/walk; [ -f out/env ] && . out/env
say(){ echo "$(date -u +%H:%M:%SZ) $*"; }
run(){ xcodebuild test-without-building -project ios/OpenCode.xcodeproj -scheme ${SCHEME:-OpenCode} -derivedDataPath dd -destination "id=$sim" -parallel-testing-enabled NO "$@"; }
unit(){ name=$1; shift; run "$@" > out/$name.log 2>&1; c=$?; grep -E "error:|✘|↳ |Test run with|Restarting after" out/$name.log | grep -v "Testing Library\|Target Platform" | sort | uniq -c | cut -c1-320 | head -70; grep -qE "Test run with [1-9]|Executed [1-9]" out/$name.log || { echo "NO TEST RAN"; tail -20 out/$name.log; c=1; }; say "$name $c"; return $c; }
phone(){ # a phone of its own for each part, without the keyboard's lesson
  sim=$(xcrun simctl create "round-$1" "iPhone 17 Pro" "$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["identifier"].split(".")[-1].startswith("iOS-26") and r["isAvailable"]][-1])')")
  xcrun simctl boot $sim; xcrun simctl bootstatus $sim > /dev/null 2>&1; say "phone $1 $sim"
  for d in com.apple.keyboard.preferences com.apple.Preferences; do xcrun simctl spawn $sim defaults write $d DidShowContinuousPathIntroduction -bool true; done
  xcrun simctl status_bar $sim override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
}
crashes(){ for f in $(find ~/Library/Logs/DiagnosticReports -name "*.ips" -newer out/mark 2>/dev/null | head -4); do echo "== $(basename "$f")"; cp "$f" $1/; python3 - "$f" <<'P'
import json,sys
head,body=open(sys.argv[1]).read().split("\n",1); d=json.loads(body); print(d.get("exception"),d.get("asi"),d.get("termination",{}).get("indicator"))
t=[t for t in d.get("threads",[]) if t.get("triggered")] or d.get("threads",[])[:1]; im=d.get("usedImages",[])
for f in t[0]["frames"][:22]: print("  ",im[f["imageIndex"]].get("name"),f.get("symbol"),f.get("sourceFile"),f.get("sourceLine"))
P
done; }
case "$1" in
compile)
  sudo xcode-select -s "$(ls -d /Applications/Xcode_26*.app | sort -V | tail -1)"; xcodebuild -version | head -1
  defaults write com.apple.dt.Xcode IDESkipMacroFingerprintValidation -bool YES
  xcrun metal --version > /dev/null 2>&1 || xcodebuild -downloadComponent MetalToolchain > /dev/null 2>&1
  ios/scripts/ensure-project.sh > out/project.log 2>&1 || tail -20 out/project.log
  xcodebuild build-for-testing -project ios/OpenCode.xcodeproj -scheme OpenCode -configuration Debug -destination "generic/platform=iOS Simulator" -derivedDataPath dd -skipMacroValidation -skipPackagePluginValidation \
    -IDEBuildingContinueBuildingAfterErrors=YES ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO > build.txt 2>&1; c=$?
  grep -A3 -E "error:|Undefined symbols" build.txt | sed "s|$PWD/||" | sort -u | head -60 | cut -c1-300; say "built $c"; exit $c;;
drawer) phone drawer; echo "sim=$sim" > out/env; touch out/mark
  unit drawer $(for t in DrawerFooterTapTests DrawerPerfGateTests DrawerTimeRevealTests DrawerTitleFadeTests DrawerSpinnerTests DrawerListTransitionTests CatchUpTests; do echo "-only-testing:OpenCodeTests/$t"; done); c=$?
  sleep 20; crashes out; exit $c;;
new) phone tests; echo "sim=$sim" > out/env
  unit new $(for t in TerminalsClientTests TerminalConnectionTests TerminalsFeatureTests OwnMachineTests AnswerVoteTests ReplyReportTests EarlierInstallTests OnlyChatsTests BesideTalkTests BesideWireTests ComposerItemProviderLoaderTests VoiceFeatureTests VoiceSessionToolsTests VoiceLatencyBudgetTests VoicePendingRequestTests VoiceHandoffParseTests VoiceSessionDelegatorTests; do echo "-only-testing:OpenCodeTests/$t"; done);;
tests) shift; phone tests; echo "sim=$sim" > out/env; unit new $(for t in "$@"; do echo "-only-testing:OpenCodeTests/$t"; done);;
pictures) phone pictures; bad=0; touch out/mark
  python3 ios/scripts/session-lab.py serve > out/fixture.log 2>&1 & sleep 3
  for t in VoicePickerTests/testTheCallsGearChangesTheVoiceAndRestartsTheCall CallFilmTests/testNight CallFilmTests/testDay FloatingCallTests/testFloatingCallStills; do
    n=$(basename $t); xcrun simctl io $sim recordVideo --codec h264 --force out/$n.mp4 > /dev/null 2>&1 & film=$!
    run -only-testing:OpenCodeUITests/$t > out/$n.log 2>&1; c=$?; kill -INT $film; wait $film 2> /dev/null; say "$t $c"; [ $c = 0 ] || { bad=1; grep "error:" out/$n.log | head -5 | cut -c1-300; }
  done; [ -d ios/.lab-output ] && cp -R ios/.lab-output out/pictures; crashes out; xcrun simctl shutdown $sim; exit $bad;;
walk) for n in $(seq 100); do git fetch -q --depth 1 https://github.com/${GITHUB_REPOSITORY}.git chore/ios-round-address 2>/dev/null && git show FETCH_HEAD:address > sealed 2>/dev/null; read -r id line < sealed; [ "$id" = "$GITHUB_RUN_ID" ] && break; id=; sleep 15; done
  [ -n "$id" ] || { say "no address came"; exit 1; }
  read -r u WALK_KEY <<< "$(printf %s "$line" | openssl enc -d -aes-256-cbc -pbkdf2 -md sha256 -a -A -pass env:RUN_KEY 2>/dev/null)"; [ ${#WALK_KEY} = 48 ] || { say "the address does not open"; exit 1; }
  echo "::add-mask::$WALK_KEY"; echo "::add-mask::$u"; phone walk; touch out/mark; face(){ xcrun simctl spawn $sim notifyutil "$@"; }
  face -s com.apple.BiometricKit.enrollmentChanged 1; face -p com.apple.BiometricKit.enrollmentChanged
  PORT=8272 WALK_ACCOUNT_URL=$u WALK_ACCOUNT_KEY=$WALK_KEY node walk/forward.mjs > door.txt 2>&1 & door=$!
  for n in $(seq 150); do grep -q forwarding door.txt && break; sleep 2; done
  (while :; do sleep 3; face -p com.apple.BiometricKit_Sim.pearl.match; done) & faces=$!
  xcrun simctl io $sim recordVideo --codec h264 --force out/walk/film.mp4 > /dev/null 2>&1 & film=$!
  TEST_RUNNER_WALK_KEY=$WALK_KEY TEST_RUNNER_WALK_SHOTS=$top/out/walk run -only-testing:OpenCodeUITests/TerminalsWalkTests 2>&1 | sed "s/$WALK_KEY/<key>/g" > out/walk/walk.log; c=${PIPESTATUS[0]}
  kill -INT $film; wait $film 2>/dev/null; kill $faces $door
  grep -E "^WALK|error:|Test Case.*(passed|failed)|crash|Restarting" out/walk/walk.log | cut -c1-1200 | head -90; tail -5 door.txt; crashes out/walk; xcrun simctl shutdown $sim; say "walk $c"; exit $c;;
all) unit all -only-testing:OpenCodeTests;;
esac
