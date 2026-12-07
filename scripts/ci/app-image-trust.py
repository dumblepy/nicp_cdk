#!/usr/bin/env python3
"""Determine app image trust scope from the GitHub event, not a branch allowlist.

This is an eligibility check, not a credential security boundary. Under the
Free-plan shared GITHUB_TOKEN model all repository writers must be trusted.
"""
import hashlib
import json
import os
import sys
from urllib.error import URLError
from urllib.parse import quote
from urllib.request import Request, urlopen


def human(login):
    return isinstance(login, str) and bool(login) and not login.lower().endswith("[bot]")


def same(left, right):
    return bool(left and right and left.lower() == right.lower())


def determine(event, name, repository, ref, actor, triggering_actor,
              publish_main, enabled, is_admin):
    if publish_main:
        if ref != "refs/heads/main" or name not in ("push", "workflow_dispatch"):
            raise ValueError("main publisher requires a main push or dispatch")
        return "main", False, "main publisher"
    sender = event.get("sender") or {}
    if not human(actor) or not human(triggering_actor):
        return "read-only", False, "non-human actor"
    if sender.get("type") != "User" or not same(sender.get("login"), actor):
        return "read-only", False, "event sender not verified"
    if name == "pull_request":
        pr = event.get("pull_request") or {}
        head = pr.get("head") or {}
        author = pr.get("user") or {}
        if not same((head.get("repo") or {}).get("full_name"), repository):
            return "read-only", False, "external fork"
        if author.get("type") != "User" or not human(author.get("login")):
            return "read-only", False, "non-human PR author"
        branch = head.get("ref", "")
        identities = [actor, triggering_actor, author["login"]]
    elif name == "workflow_dispatch" and ref.startswith("refs/heads/"):
        branch = ref.removeprefix("refs/heads/")
        identities = [actor, triggering_actor]
    else:
        return "read-only", False, "unsupported event"
    if not branch or branch == "main":
        return "read-only", False, "not a working branch"
    scope = "branch-" + hashlib.sha256(
        (repository + "\0" + branch).encode()).hexdigest()[:32]
    if not enabled:
        return scope, False, "candidate publisher not enabled"
    for login in dict.fromkeys(identity.lower() for identity in identities):
        if not is_admin(login):
            return scope, False, "repository administrator not verified"
    return scope, True, "same-repository administrator-managed branch"


def admin_checker(event, repository, token, api_url):
    owner = (event.get("repository") or {}).get("owner") or {}
    personal_owner = owner.get("login") if owner.get("type") == "User" else None

    def check(login):
        # A personal repository's owner is its administrator. For organization
        # repositories or other collaborators, require explicit API evidence.
        if same(login, personal_owner) and same(login, repository.split("/")[0]):
            return True
        if not token:
            return False
        url = (api_url.rstrip("/") + "/repos/" + repository
               + "/collaborators/" + quote(login, safe="") + "/permission")
        request = Request(url, headers={
            "Authorization": "Bearer " + token,
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "nicp-cdk-app-image-trust",
        })
        try:
            with urlopen(request, timeout=10) as response:
                data = json.load(response)
            return data.get("permission") == "admin"
        except (URLError, OSError, ValueError):
            # No authorization evidence is not permission to publish.
            print("::warning::Could not verify repository administrator permission; using read-only path.",
                  file=sys.stderr)
            return False

    return check


def selftest():
    repo = "owner/repo"
    user = {"login": "owner", "type": "User"}
    pr = {"sender": user, "pull_request": {
        "head": {"ref": "101-new", "repo": {"full_name": repo}},
        "user": user,
    }}
    admin = lambda login: login == "owner"
    def run(payload=pr, name="pull_request", ref="refs/pull/98/merge",
            actor="owner", trigger="owner", main=False, enabled=True, check=admin):
        return determine(payload, name, repo, ref, actor, trigger, main, enabled, check)
    scope, candidate, _ = run()
    assert candidate and scope.startswith("branch-")
    other = json.loads(json.dumps(pr))
    other["pull_request"]["head"]["ref"] = "102-another"
    assert run(other)[1] and run(other)[0] != scope
    dispatch = {"sender": user}
    assert run(dispatch, "workflow_dispatch", "refs/heads/101-new")[:2] == (scope, True)
    assert run(enabled=False)[:2] == (scope, False)
    assert run(check=lambda _: False)[:2] == (scope, False)
    assert run(trigger="outsider")[:2] == (scope, False)
    other["pull_request"]["user"] = {"login": "outsider", "type": "User"}
    assert not run(other)[1]
    other["pull_request"]["head"]["repo"]["full_name"] = "fork/repo"
    assert run(other)[:2] == ("read-only", False)
    bot = json.loads(json.dumps(pr))
    bot["pull_request"]["user"] = {"login": "dependabot[bot]", "type": "Bot"}
    assert run(bot)[:2] == ("read-only", False)
    assert run(actor="dependabot[bot]")[:2] == ("read-only", False)
    assert run(actor="different")[:2] == ("read-only", False)
    assert run(dispatch, "workflow_dispatch", "refs/tags/v1")[:2] == ("read-only", False)
    assert run(dispatch, "push", "refs/heads/main", main=True)[:2] == ("main", False)
    try:
        run(main=True)
    except ValueError:
        pass
    else:
        raise AssertionError("PR cannot use main publisher")
    owner_event = {"repository": {"owner": user}}
    assert admin_checker(owner_event, repo, "", "")("owner")
    assert not admin_checker(owner_event, repo, "", "")("outsider")
    assert not admin_checker({"repository": {"owner": {"login": "owner", "type": "Organization"}}},
                             repo, "", "")("owner")
    print("app image dynamic trust scope selftest passed")


def main():
    if sys.argv[1:] == ["selftest"]:
        selftest()
        return
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as file:
        event = json.load(file)
    repository = os.environ["GITHUB_REPOSITORY"]
    scope, candidate, reason = determine(
        event, os.environ["GITHUB_EVENT_NAME"], repository, os.environ["GITHUB_REF"],
        os.environ["GITHUB_ACTOR"], os.environ["TRIGGERING_ACTOR"],
        os.environ["PUBLISH_MAIN"] == "true",
        os.environ.get("APP_PR_PUBLISH_ENABLED", "true").lower() == "true",
        admin_checker(event, repository, os.environ.get("GH_TOKEN", ""),
                      os.environ["GITHUB_API_URL"]))
    print(f"app image trust: {reason}; scope={scope}; candidate={str(candidate).lower()}",
          file=sys.stderr)
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        output.write(f"scope={scope}\ncandidate={str(candidate).lower()}\n")


if __name__ == "__main__":
    main()
