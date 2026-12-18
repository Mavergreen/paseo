# platform: host-agnostic
"""Resolve a Renovate version bump to the GitHub release's Intel Mac ZIP digest."""
import json
import re
import subprocess


def pin(version, release):
    if (release["tag_name"] != "v" + version or release["draft"] is not False
            or release["prerelease"] is not False):
        raise ValueError("expected the requested stable release")
    name = f"Paseo-{version}-x64.zip"
    asset, = [a for a in release["assets"] if a["name"] == name]
    digest = asset.get("digest")
    if not isinstance(digest, str) or not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
        raise ValueError(f"missing or invalid SHA256 for {name}")
    return digest[7:]


def upstream(ref):
    value = subprocess.check_output(["git", "show", ref + ":UPSTREAM_VERSION"], text=True).strip()
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", value):
        raise ValueError("invalid UPSTREAM_VERSION")
    return value


def main():
    version = upstream("HEAD")
    current = upstream("origin/main")
    if version == current:
        return
    if tuple(map(int, version.split("."))) <= tuple(map(int, current.split("."))):
        raise ValueError("expected a newer Paseo version")
    release = subprocess.check_output(["gh", "api", f"repos/getpaseo/paseo/releases/tags/v{version}"])
    digest = pin(version, json.loads(release))
    old = subprocess.check_output(["git", "show", "HEAD:components/paseo/version"], text=True)
    if old != f"SHA256={digest}\n":
        print(digest)


if __name__ == "__main__":
    main()
