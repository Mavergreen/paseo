#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
python3 - <<'PYTHON'
import yaml
for workflow in ("release", "qualify"):
    with open(f".github/workflows/{workflow}.yml") as stream:
        jobs = yaml.safe_load(stream)["jobs"]
    steps = jobs["on-mavericks"]["steps"]
    [index] = [i for i, step in enumerate(steps)
               if step.get("uses", "").startswith("Mavergreen/mavericks-vm@")]
    vm, fetch, installed = steps[index:index + 3]
    inputs = vm["with"]
    assert inputs["envs"] == "PASEO_EXPECT_VERSION"
    assert inputs["copyback"] == inputs["cache-after-prepare"] == "false"
    assert inputs["aqua-session"] == "true"
    assert inputs["run"].index("guest-firewall.sh") < inputs["run"].index("qualify-stock.sh")
    assert fetch["run"].strip() == "sh tests/fixtures/fetch-aquawebkit.sh"
    assert installed["shell"] == "mavericks {0}"
    assert "sh tests/qualify-installed.sh" in installed["run"]
    assert any("sparkle-check " in step.get("run", "") and "standalone" in step["run"]
               and "qualify-desktop.sh" in step["run"] for step in steps[index + 2:])
    if workflow == "release":
        assert "on-mavericks" in jobs["publish"]["needs"]
        digest = jobs["aquawebkit-digest"]
        assert not {"if", "needs", "continue-on-error"} & digest.keys(), \
            "run aquawebkit-digest on pushes too: they report the same required check for the same commit"
        assert digest["steps"][-1]["run"].strip() == "sh tests/fixtures/fetch-aquawebkit.sh"
        assert not any({"if", "continue-on-error"} & step.keys() for step in digest["steps"])
        assert "aquawebkit-digest" in jobs["required"]["needs"]
        assert any(step.get("uses", "").startswith("actions/download-artifact@")
                   and step["with"]["name"] == "paseo" for step in steps[:index])
        assert "--disposable-release-guest" in installed["run"]
    else:
        assert "--disposable-provisioned-guest" in installed["run"]
print("PASS both VM jobs require stock refusal before provisioning")
print("PASS every run checks the pinned WebKit digest and the required gate needs it")
PYTHON
root=$PWD
work=$(mktemp -d "${TMPDIR:-/tmp}/paseo-vm.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir deps components components/aquawebkit
cp "$root/components/aquawebkit/version" components/aquawebkit/
guard() { sh "$root/tests/fixtures/check-guest-mode.sh" "$@"; }
release=--disposable-release-guest
for phase in --disposable-stock-guest --disposable-provisioned-guest --disposable-aqua-guest; do
  guard "$phase" "$release"
  if guard "$phase" "$phase"; then exit 1; fi
  if guard "$phase" ""; then exit 1; fi
  touch PUBLISH_HOLD
  guard "$phase" "$phase"
  if guard "$phase" "$release"; then exit 1; fi
  rm PUBLISH_HOLD
done
echo 'PASS held and release guest modes are mutually exclusive'

cat >gh <<'STUB'
#!/bin/sh
set -eu
. components/aquawebkit/version
test "$*" = "release download $VERSION -R Wowfunhappy/WebKit -p Aqua.WebKit.dmg -D deps"
printf 'fixture %s' "$VERSION" >deps/Aqua.WebKit.dmg
STUB
chmod +x gh
fetch() { env -i PATH="$PWD:/usr/bin:/bin" sh "$root/tests/fixtures/fetch-aquawebkit.sh"; }
if fetch >mismatch.log 2>&1; then exit 1; fi
test -f deps/Aqua.WebKit.dmg
digest=$(shasum -a 256 deps/Aqua.WebKit.dmg)
printf '\nSHA256=%s\n' "${digest%% *}" >>components/aquawebkit/version
fetch
echo 'PASS guest-only WebKit download checks the pinned digest'
sed 's/^VERSION=.*/&.1/' components/aquawebkit/version >bumped
mv bumped components/aquawebkit/version
if fetch >bump.log 2>&1; then exit 1; fi
grep -F 'deps/Aqua.WebKit.dmg: FAILED' bump.log
echo 'PASS a VERSION-only WebKit bump fails until its digest is updated'
