# One heavy build at a time on the 8 GB MacBook Air: check `pgrep -fl xcodebuild` first.
test:
    cd Packages/InfraForgeKit && swift test -j 2

test-linux:
    scripts/test-linux.sh

ipa:
    scripts/build-ipa.sh
