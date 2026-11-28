#!/usr/bin/env bats

load test_helper

setup() {
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    export GIT_AUTHOR_NAME=Fixture GIT_AUTHOR_EMAIL=fixture@example.test
    export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
    export INSTALLED="$BATS_TEST_TMPDIR/installed"
    remote="$BATS_TEST_TMPDIR/remote"
    checkout="$BATS_TEST_TMPDIR/checkout"
    git init -q -b main "$remote"
    printf '%s\n' 'echo installed > "$INSTALLED"' > "$remote/install.sh"
    git -C "$remote" add install.sh
    git -C "$remote" commit -qm base
    git clone -q "$remote" "$checkout"
    ssh-keygen -q -t ed25519 -N '' -f "$BATS_TEST_TMPDIR/key"
    printf 'release@example.test %s\n' "$(cat "$BATS_TEST_TMPDIR/key.pub")" > "$BATS_TEST_TMPDIR/signers"
    git -C "$checkout" config gpg.ssh.allowedSignersFile "$BATS_TEST_TMPDIR/signers"
    git -C "$remote" config gpg.format ssh
    git -C "$remote" config user.signingkey "$BATS_TEST_TMPDIR/key"
    git -C "$remote" commit --allow-empty -q -S -m release
    git -C "$remote" tag -s v1.0.3 -m release
    write_config <<CFG
SECLOG_REPO_DIR="$checkout"
ALLOW_CUSTOM_REPO_DIR=1
EXPECTED_UPDATE_ORIGIN="$remote"
UPDATE_SIGNER="release@example.test"
CFG
    mock systemctl <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
    mock logger <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
}

@test "release update installs the exact SSH signed tag" {
    run bash "$REPO_ROOT/bin/seclog-update" --yes
    [ "$status" -eq 0 ]
    [ -s "$INSTALLED" ]
    [ "$(git -C "$checkout" rev-parse HEAD)" = "$(git -C "$remote" rev-parse HEAD)" ]
}

@test "branch update rejects a partial SSH principal" {
    echo 'UPDATE_SIGNER="example.test"' >> "$SECLOG_CONFIG"
    run bash "$REPO_ROOT/bin/seclog-update" --yes --channel branch
    [ "$status" -ne 0 ]
    [[ $output == *"unexpected identity"* ]]
    [ ! -e "$INSTALLED" ]
}

@test "update preserves a locally edited installer" {
    echo '# local change' >> "$checkout/install.sh"
    run bash "$REPO_ROOT/bin/seclog-update" --yes
    [ "$status" -ne 0 ]
    [[ $output == *"local changes"* ]]
    [ ! -e "$INSTALLED" ]
}

@test "a retry finishes installation after a failed service restart" {
    mock systemctl <<'MOCK'
#!/usr/bin/env bash
exit 1
MOCK
    run bash "$REPO_ROOT/bin/seclog-update" --yes
    [ "$status" -ne 0 ]
    [ -s "$INSTALLED" ]
    mock systemctl <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
    run bash "$REPO_ROOT/bin/seclog-update" --yes
    [ "$status" -eq 0 ]
    [[ $output == *"VERIFIED: yes"* ]]
    run bash "$REPO_ROOT/bin/seclog-update" --yes
    [[ $output == *"already up to date"* ]]
}
