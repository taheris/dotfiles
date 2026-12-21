# Agent Instructions

Use the user's host OS branch: `linux` or `darwin`, NOT the container OS.

Update `README.md` only when necessary.

## Land

```bash
git add <files>
git commit -m "..."
git push origin HEAD
```

## Verify

```bash
nix fmt
make check
make test
make build
```

## Temporary fixes

State when each workaround can be removed. Link an upstream issue, PR, or
fix tracker when available.
