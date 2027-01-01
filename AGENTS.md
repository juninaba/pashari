# Pashari

## Comments

- Do not write code comments. This includes `///` documentation, `// MARK:` and
  comments in tests, scripts and workflows. Use a clear name instead, and put
  the reason for a change in the commit message or the pull request.
- The only exception is a constraint that the code cannot show and that a reader
  would break without knowing, such as a lock the caller must hold. Keep it to
  one line, add it to `Scripts/allowed-comments.txt`, and explain it in the pull
  request.
- Run `Scripts/check-comments.py` before you push or open a pull request, and
  delete what it reports. CI runs it too.
