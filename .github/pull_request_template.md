## Summary

<!-- What does this change do, and why? Link related issues, for example "Fixes #42". -->

## Testing

<!-- How did you test it? Devices, simulators, or servers used. -->

## Checklist

- [ ] `swift build` and `swift test` pass from the repository root
- [ ] Tests are added or updated for the changed behavior
- [ ] Wire-format changes stay compatible with the Python reference implementation, with test vectors from `tools/gen_vectors.py` (or the matching `tools/gen_*_vectors.py` script)
- [ ] Network input is treated as untrusted: bounds are checked and malformed input never crashes
- [ ] UI and UX changes follow the design system (`design/README.md`) and use only existing components (or the description says which screen has no mockup)
- [ ] A new component comes with a matching design system update in `design/`, in its own `docs (design): ...` commit, and the description explains why it is needed, with concrete examples such as screenshots
- [ ] Screenshots are attached for interface changes
- [ ] New functions have documentation comments; new command-line operations are documented in `TECHNICAL.md`
- [ ] Every commit message follows the format in `CONTRIBUTING.md` and `AGENTS.md`
