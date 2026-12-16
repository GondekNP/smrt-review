# Working on calc

- Every public function has type hints and a one-line docstring.
- Bad input raises `ValueError` with a message saying what was wrong. Never return a default silently.
- Tests live in `tests/`, one test per behaviour, and assert on exact values.
