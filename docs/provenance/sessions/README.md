# Session records

From 18 December 2026, each working session that changes this repository gets a record here,
named `<date>-<session>-<topic>.md`. A record lists every model and setting used, the prompts as
given, the agents' main outputs, failed commands, reviews, the tests actually run, AI errors and
the owner's edits.

Records are generated from the T3 Code session database with `tools/provenance/provenance.py`,
scrubbed of private details of the development setup, and then edited. The full, unscrubbed export
is kept privately. Its SHA-256 is printed in each record, so it can be produced on request and
checked against the published hash.
