## Summary

Describe what this PR changes and why.

## Checklist

- [ ] `make test` passes (with Thread Sanitizer enabled)
- [ ] `make check-concurrency` passes with zero strict-concurrency warnings
- [ ] `make build` succeeds
- [ ] Updated `generate_xcodeproj.py` if any source or resource files were added/removed
- [ ] No real-time audio thread allocations, locks, or ARC retains (`[weak self]`)
