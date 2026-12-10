# Coding standards
Judgement calls only; scripts and tests cover the rest.

- Every sandbox exclusion names one command and carries a reason in the commit message that adds it.
- The pre-bash hook returns "allow" for the commands it wraps: sandboxed commands are auto-approved anyway. Deny rules only see the wrapped text, so the hook's own deny check on the original command is the guard.
