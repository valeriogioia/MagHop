#!/usr/bin/env python3
# MagHop - Copyright (c) 2026 Valerio Gioia
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

"""Prepare a MagHop release: version, build number, changelog, commit and tag.

The script edits ``App/Version.xcconfig`` and ``CHANGELOG.md``, commits the result
and creates the release tag. It never pushes and never uploads a build: it prints
the commands for the next step instead. ``docs/releasing.md`` describes the whole
release process.

Usage, from the repository root::

    tools/release.py status              # version, last release, changes waiting
    tools/release.py prepare 1.2.0       # start release 1.2.0
    tools/release.py build               # one more upload of the same version
    tools/release.py tag                 # tag the commit that ships
    tools/release.py notes [VERSION]     # print the release notes of a version

``prepare`` and ``build`` accept ``--dry-run`` (show the changes, write nothing)
and ``--no-commit`` (edit the files, leave the commit to you).
"""

import argparse
import datetime
import difflib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERSION_FILE = "App/Version.xcconfig"
CHANGELOG_FILE = "CHANGELOG.md"
UNRELEASED_HEADING = "## Unreleased"
VERSION_PATTERN = re.compile(r"^\d+\.\d+\.\d+$")
RELEASE_BRANCH_PATTERN = re.compile(r"^(main|release/.+)$")


class ReleaseError(Exception):
    """A problem that stops the release, with a message for the user."""


def git(*arguments, check=True):
    """Run git in the repository root and return its trimmed standard output."""
    result = subprocess.run(
        ["git", *arguments], cwd=ROOT, capture_output=True, text=True, check=False
    )
    if check and result.returncode != 0:
        raise ReleaseError(f"git {' '.join(arguments)} failed: {result.stderr.strip()}")
    return result.stdout.strip()


def read_file(path, ref=None):
    """Return the text of a repository file, from the working tree or from a commit."""
    if ref is None:
        return (ROOT / path).read_text(encoding="utf-8")
    return git("show", f"{ref}:{path}") + "\n"


def parse_version_file(text):
    """Return the marketing version and the build number found in the xcconfig text."""
    version = re.search(r"^MARKETING_VERSION\s*=\s*(\S+)\s*$", text, re.MULTILINE)
    build = re.search(r"^CURRENT_PROJECT_VERSION\s*=\s*(\d+)\s*$", text, re.MULTILINE)
    if version is None or build is None:
        raise ReleaseError(
            f"{VERSION_FILE} must set MARKETING_VERSION and CURRENT_PROJECT_VERSION"
        )
    return version.group(1), int(build.group(1))


def render_version_file(text, version, build):
    """Return the xcconfig text with the given marketing version and build number."""
    text = re.sub(
        r"^(MARKETING_VERSION\s*=\s*)\S+[ \t]*$", rf"\g<1>{version}", text, flags=re.MULTILINE
    )
    return re.sub(
        r"^(CURRENT_PROJECT_VERSION\s*=\s*)\d+[ \t]*$", rf"\g<1>{build}", text, flags=re.MULTILINE
    )


def version_key(version):
    """Return a version such as "1.2.0" as a tuple of integers, for comparison."""
    return tuple(int(part) for part in version.split("."))


def split_changelog(text):
    """Split the changelog into its preamble and its ``## `` sections.

    Returns the text before the first section and a list of (heading, body) pairs.
    Each body keeps its own line breaks, without the heading line.
    """
    lines = text.splitlines(keepends=True)
    preamble, sections, current = [], [], None
    for line in lines:
        if line.startswith("## "):
            current = [line.rstrip("\n"), []]
            sections.append(current)
        elif current is None:
            preamble.append(line)
        else:
            current[1].append(line)
    return "".join(preamble), [(heading, "".join(body)) for heading, body in sections]


def join_changelog(preamble, sections):
    """Build the changelog text from its preamble and (heading, body) sections."""
    parts = [preamble]
    for heading, body in sections:
        body = body.strip("\n")
        parts.append(heading + "\n\n" + (body + "\n\n" if body else ""))
    return "".join(parts).rstrip("\n") + "\n"


def find_section(sections, name):
    """Return the index of the section whose heading names the given version or title."""
    pattern = re.compile(rf"^## {re.escape(name)}(\s|$)")
    for index, (heading, _) in enumerate(sections):
        if pattern.match(heading):
            return index
    return None


def entry_titles(body):
    """Return the titles of the ``### `` entries in a changelog section body."""
    return [line[4:].strip() for line in body.splitlines() if line.startswith("### ")]


def require_unreleased(sections):
    """Return the index of the Unreleased section, or stop when the changelog has none."""
    index = find_section(sections, "Unreleased")
    if index is None:
        raise ReleaseError(f"{CHANGELOG_FILE} has no '{UNRELEASED_HEADING}' section")
    return index


def require_clean_tree():
    """Stop when tracked files have uncommitted changes."""
    if git("status", "--porcelain", "--untracked-files=no"):
        raise ReleaseError("the working tree has uncommitted changes: commit them first")


def require_release_branch(any_branch):
    """Stop unless the current branch is main or a release branch."""
    branch = git("rev-parse", "--abbrev-ref", "HEAD")
    if not any_branch and not RELEASE_BRANCH_PATTERN.match(branch):
        raise ReleaseError(
            f"releases are prepared on main or on release/*, not on '{branch}' "
            "(pass --any-branch to override)"
        )


def tag_exists(tag):
    """Return whether the repository already has the given tag."""
    return bool(git("rev-parse", "-q", "--verify", f"refs/tags/{tag}", check=False))


def show_diff(path, before, after):
    """Print a unified diff between two versions of a file."""
    diff = difflib.unified_diff(
        before.splitlines(keepends=True), after.splitlines(keepends=True),
        fromfile=f"a/{path}", tofile=f"b/{path}",
    )
    sys.stdout.writelines(diff)


def apply_changes(changes, message, options):
    """Write the changed files and commit them, or only show them in a dry run.

    ``changes`` maps a repository path to its (before, after) text.
    """
    for path, (before, after) in changes.items():
        if before != after and options.dry_run:
            show_diff(path, before, after)
    if options.dry_run:
        print("\nDry run: nothing was written.")
        return
    changed = [path for path, (before, after) in changes.items() if before != after]
    for path in changed:
        (ROOT / path).write_text(changes[path][1], encoding="utf-8")
    if options.no_commit:
        print("Files updated, not committed:", ", ".join(changed))
        return
    git("add", "--", *changed)
    git("commit", "-m", message)
    print(f"Committed: {message.splitlines()[0]}")


def command_status(_options):
    """Print the current version, the last release tag and the changes waiting."""
    version, build = parse_version_file(read_file(VERSION_FILE))
    _, sections = split_changelog(read_file(CHANGELOG_FILE))
    waiting = entry_titles(sections[require_unreleased(sections)][1])
    last_tag = git("describe", "--tags", "--abbrev=0", "--match", "v[0-9]*", check=False)
    print(f"Version in {VERSION_FILE}: {version} (build {build})")
    if last_tag:
        commits = git("rev-list", "--count", f"{last_tag}..HEAD")
        print(f"Last release tag: {last_tag} ({commits} commits since)")
    else:
        print("Last release tag: none yet")
    released = find_section(sections, version) is not None
    print(f"Changelog section for {version}: {'present' if released else 'not yet'}")
    print(f"Changes waiting under Unreleased: {len(waiting)}")
    for title in waiting:
        print(f"  - {title}")


def command_prepare(options):
    """Start a release: set the version, raise the build number, move the changelog."""
    new_version = options.version
    if not VERSION_PATTERN.match(new_version):
        raise ReleaseError("the version must look like 1.2.0 (three numbers)")
    if not options.dry_run:
        require_clean_tree()
    require_release_branch(options.any_branch)
    if tag_exists(f"v{new_version}"):
        raise ReleaseError(f"tag v{new_version} already exists: that version is released")

    version_text = read_file(VERSION_FILE)
    current_version, build = parse_version_file(version_text)
    if version_key(new_version) < version_key(current_version):
        raise ReleaseError(f"{new_version} is lower than the current version {current_version}")

    changelog_text = read_file(CHANGELOG_FILE)
    preamble, sections = split_changelog(changelog_text)
    unreleased = require_unreleased(sections)
    if find_section(sections, new_version) is not None:
        raise ReleaseError(
            f"{CHANGELOG_FILE} already has a section for {new_version}: "
            "use 'build' for one more upload of the same version"
        )
    body = sections[unreleased][1]
    if not entry_titles(body) and not options.allow_empty:
        raise ReleaseError(
            "nothing is waiting under Unreleased (pass --allow-empty to release anyway)"
        )

    new_build = build + 1
    date = options.date or datetime.date.today().isoformat()
    sections[unreleased] = (UNRELEASED_HEADING, "")
    sections.insert(unreleased + 1, (f"## {new_version} - {date}", body))
    message = (
        f"chore (release {new_version}, version file and changelog): build {new_build}\n\n"
        f"- Set the version to {new_version} and the build number to {new_build}\n"
        f"- Move the Unreleased changelog entries under {new_version}"
    )
    apply_changes(
        {
            VERSION_FILE: (version_text, render_version_file(version_text, new_version, new_build)),
            CHANGELOG_FILE: (changelog_text, join_changelog(preamble, sections)),
        },
        message,
        options,
    )
    if not options.dry_run:
        print(f"\nMagHop {new_version} (build {new_build}) is prepared. Next:")
        print("  1. Run the tests, then archive and upload the build (see docs/releasing.md).")
        print("  2. If a fix is needed, commit it and run: tools/release.py build")
        print("  3. When the build that ships is chosen, run: tools/release.py tag")


def command_build(options):
    """Raise the build number for one more upload of the version being released."""
    if not options.dry_run:
        require_clean_tree()
    require_release_branch(options.any_branch)
    version_text = read_file(VERSION_FILE)
    version, build = parse_version_file(version_text)
    if tag_exists(f"v{version}"):
        raise ReleaseError(
            f"tag v{version} already exists: start a new version with 'prepare'"
        )
    new_build = build + 1

    changelog_text = read_file(CHANGELOG_FILE)
    preamble, sections = split_changelog(changelog_text)
    unreleased = require_unreleased(sections)
    released = find_section(sections, version)
    details = [f"- Raise the build number to {new_build}"]
    late_entries = sections[unreleased][1].strip("\n")
    if released is not None and late_entries:
        # Fixes made after 'prepare' belong to the version being released.
        heading, body = sections[released]
        sections[released] = (heading, late_entries + "\n\n" + body.strip("\n"))
        sections[unreleased] = (UNRELEASED_HEADING, "")
        details.append(f"- Move the new changelog entries under {version}")
    message = (
        f"chore (release {version}, version file): build {new_build}\n\n" + "\n".join(details)
    )
    apply_changes(
        {
            VERSION_FILE: (version_text, render_version_file(version_text, version, new_build)),
            CHANGELOG_FILE: (changelog_text, join_changelog(preamble, sections)),
        },
        message,
        options,
    )
    if not options.dry_run:
        print(f"\nMagHop {version} is now at build {new_build}. Archive and upload it.")


def command_tag(options):
    """Create the release tag on the commit whose build ships."""
    ref = options.commit
    commit = git("rev-parse", "--verify", f"{ref}^{{commit}}")
    if ref == "HEAD":
        require_clean_tree()
    version, build = parse_version_file(read_file(VERSION_FILE, ref=commit))
    tag = f"v{version}"
    if tag_exists(tag):
        raise ReleaseError(f"tag {tag} already exists")
    _, sections = split_changelog(read_file(CHANGELOG_FILE, ref=commit))
    if find_section(sections, version) is None:
        raise ReleaseError(
            f"{CHANGELOG_FILE} at {commit[:7]} has no section for {version}: run 'prepare' first"
        )
    waiting = entry_titles(sections[require_unreleased(sections)][1])
    if waiting and not options.allow_unreleased:
        raise ReleaseError(
            f"{len(waiting)} changelog entries at {commit[:7]} are still under Unreleased. "
            "Run 'build' to add them to this version, tag an earlier commit with --commit, "
            "or pass --allow-unreleased"
        )
    git("tag", "-a", tag, "-m", f"MagHop {version} (build {build})", commit)
    branch = git("rev-parse", "--abbrev-ref", "HEAD")
    print(f"Created tag {tag} on {commit[:7]}: MagHop {version} (build {build}).")
    print("Nothing was pushed. To publish the source of this release:")
    print(f"  git push origin {branch} {tag}")
    print(f"  tools/release.py notes {version} | gh release create {tag} "
          f"--title 'MagHop {version}' --notes-file -")


def command_notes(options):
    """Print the changelog section of a version, for the release notes."""
    _, sections = split_changelog(read_file(CHANGELOG_FILE))
    version = options.version or parse_version_file(read_file(VERSION_FILE))[0]
    index = find_section(sections, version)
    if index is None:
        raise ReleaseError(f"{CHANGELOG_FILE} has no section for {version}")
    print(sections[index][1].strip("\n"))


def build_parser():
    """Return the command-line parser with one subcommand per release step."""
    parser = argparse.ArgumentParser(
        description="Prepare a MagHop release. See docs/releasing.md."
    )
    commands = parser.add_subparsers(dest="command", required=True)

    status = commands.add_parser("status", help="show the version and the changes waiting")
    status.set_defaults(run=command_status)

    prepare = commands.add_parser("prepare", help="start a release")
    prepare.add_argument("version", help="the new version, for example 1.2.0")
    prepare.add_argument("--date", help="release date for the changelog (default: today)")
    prepare.add_argument("--allow-empty", action="store_true",
                         help="release even when nothing is under Unreleased")
    build = commands.add_parser("build", help="raise the build number for one more upload")
    for command, run in ((prepare, command_prepare), (build, command_build)):
        command.add_argument("--dry-run", action="store_true",
                             help="show the changes without writing them")
        command.add_argument("--no-commit", action="store_true",
                             help="edit the files and leave the commit to you")
        command.add_argument("--any-branch", action="store_true",
                             help="allow a branch other than main or release/*")
        command.set_defaults(run=run)

    tag = commands.add_parser("tag", help="tag the commit that ships")
    tag.add_argument("--commit", default="HEAD", help="the commit to tag (default: HEAD)")
    tag.add_argument("--allow-unreleased", action="store_true",
                     help="tag even when entries are still under Unreleased")
    tag.set_defaults(run=command_tag)

    notes = commands.add_parser("notes", help="print the release notes of a version")
    notes.add_argument("version", nargs="?", help="default: the version in the version file")
    notes.set_defaults(run=command_notes)
    return parser


def main():
    """Run the chosen subcommand and report a release problem as one line."""
    options = build_parser().parse_args()
    try:
        options.run(options)
    except ReleaseError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
