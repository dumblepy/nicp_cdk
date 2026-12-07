#!/usr/bin/env python3
"""Compute a versioned CI toolchain identity from the actual build context."""
import argparse
import hashlib
import json
import os
import re
import tempfile
from pathlib import Path

CONTEXT = "docker/app"
DOCKERFILE = "develop.Dockerfile"
TARGET = "app"
PLATFORM = "linux/amd64"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def identity(context, target=TARGET, platform=PLATFORM, args=None, epoch=""):
    args = args or {}
    entries = []
    for path in sorted(context.rglob("*")):
        if path.is_symlink():
            raise ValueError(f"symlinks are not allowed in the CI app context: {path}")
        if path.is_dir():
            continue
        if not path.is_file():
            raise ValueError(f"invalid app context entry: {path}")
        entries.append([path.relative_to(context).as_posix(), path.stat().st_mode & 0o777, sha(path.read_bytes())])
    if not any(entry[0] == DOCKERFILE for entry in entries):
        raise ValueError("app Dockerfile missing")
    inputs = dict(schema=2, target=target, platform=platform, build_args=args,
                  refresh_epoch=epoch, dockerfile=DOCKERFILE, context=entries)
    digest = sha(json.dumps(inputs, sort_keys=True, separators=(",", ":")).encode())
    return digest, entries


def refs(repository, scope, context, target, platform, args, epoch):
    if not re.fullmatch(r"[a-z0-9_.-]+/[a-z0-9_.-]+", repository):
        raise ValueError("invalid repository")
    if not re.fullmatch(r"main|read-only|branch-[0-9a-f]{32}", scope):
        raise ValueError("invalid trust scope")
    if not re.fullmatch(r"linux/(amd64|arm64)", platform):
        raise ValueError("unsupported platform")
    if not re.fullmatch(r"[a-zA-Z0-9_-]+", target):
        raise ValueError("invalid target")
    digest, entries = identity(context, target, platform, args, epoch)
    arch = platform.replace("/", "-")
    main = f"ghcr.io/{repository}-app"
    candidate = f"{main}-pr"
    tag = f"v2-{digest}-{arch}"
    main_ref = f"{main}:{tag}"
    candidate_ref = f"{candidate}:{scope}-{tag}" if scope.startswith("branch-") else ""
    # A refresh epoch starts a new layer-cache namespace as well as a new
    # image key, so old apt/toolchain layers cannot defeat an explicit refresh.
    cache_suffix = f"-e{sha(epoch.encode())[:16]}" if epoch else ""
    main_cache = f"{main}:buildcache-main-{arch}{cache_suffix}"
    branch_cache = f"{candidate}:buildcache-{scope}-{arch}{cache_suffix}" if candidate_ref else ""
    return dict(key=digest, scope=scope, main_ref=main_ref, candidate_ref=candidate_ref,
                publish_ref=main_ref if scope == "main" else candidate_ref,
                main_cache=main_cache,
                branch_cache=branch_cache, cache_ref=main_cache if scope == "main" else branch_cache,
                context=CONTEXT, file=f"{CONTEXT}/{DOCKERFILE}", target=target, platform=platform,
                build_args="\n".join(f"{k}={v}" for k, v in sorted(args.items())))


def selftest():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        context = root / "app"
        context.mkdir()
        dockerfile = context / DOCKERFILE
        dockerfile.write_text("FROM ubuntu:26.04\n")
        dockerfile.chmod(0o644)
        base, _ = identity(context)
        (root / "source.rs").write_text("source-only change")
        assert identity(context)[0] == base
        assert identity(context, args={"TOOL_VERSION": "2"})[0] != base
        assert identity(context, target="other")[0] != base
        assert identity(context, platform="linux/arm64")[0] != base
        assert identity(context, epoch="2")[0] != base
        dockerfile.write_text("FROM ubuntu:26.04\n# change\n")
        assert identity(context)[0] != base
        dockerfile.write_text("FROM ubuntu:26.04\n")
        (context / "input.txt").write_text("extra")
        assert identity(context)[0] != base
        (context / "input.txt").unlink()
        dockerfile.chmod(0o755)
        assert identity(context)[0] != base
        dockerfile.chmod(0o644)
        assert identity(context)[0] == base
        (context / "bad-link").symlink_to(dockerfile)
        try:
            identity(context)
        except ValueError:
            pass
        else:
            raise AssertionError("symlink accepted")
        (context / "bad-link").unlink()
        a = refs("owner/repo", "branch-" + "1"*32, context, TARGET, PLATFORM, {}, "")
        b = refs("owner/repo", "branch-" + "2"*32, context, TARGET, PLATFORM, {}, "")
        m = refs("owner/repo", "main", context, TARGET, PLATFORM, {}, "")
        assert a["key"] == b["key"] == m["key"]
        assert a["publish_ref"] != b["publish_ref"] != m["publish_ref"]
        assert a["cache_ref"] != b["cache_ref"] != m["cache_ref"]
        assert m["cache_ref"] == a["main_cache"]
        assert m["candidate_ref"] == ""
        refreshed = refs("owner/repo", "main", context, TARGET, PLATFORM, {}, "new")
        assert refreshed["main_cache"] != m["main_cache"]
        assert refreshed["key"] != m["key"]
        assert refreshed["branch_cache"] == ""
        print("app image identity and trust-scope selftest passed")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["key", "selftest"])
    parser.add_argument("--scope", default="read-only")
    parser.add_argument("--repository", default=os.environ.get("GITHUB_REPOSITORY", "").lower())
    parser.add_argument("--target", default=TARGET)
    parser.add_argument("--platform", default=PLATFORM)
    parser.add_argument("--epoch", default=os.environ.get("APP_IMAGE_REFRESH_EPOCH", ""))
    parser.add_argument("--build-arg", action="append", default=[])
    options = parser.parse_args()
    if options.command == "selftest":
        selftest()
        return
    args = {}
    for arg in options.build_arg:
        name, sep, value = arg.partition("=")
        if not sep or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name) or "\n" in value or "\r" in value:
            parser.error("build arguments must be single-line NAME=VALUE pairs")
        if name in args:
            parser.error("duplicate build argument")
        args[name] = value
    data = refs(options.repository, options.scope, Path(CONTEXT), options.target,
                options.platform, args, options.epoch)
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        for name, value in data.items():
            if name == "build_args":
                output.write(f"{name}<<APP_BUILD_ARGS_EOF\n{value}\nAPP_BUILD_ARGS_EOF\n")
            else:
                output.write(f"{name}={value}\n")
    print(f"app image key={data['key']} scope={data['scope']} platform={data['platform']}")


if __name__ == "__main__":
    main()
