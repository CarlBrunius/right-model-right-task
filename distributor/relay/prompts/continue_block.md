## Continue

(a) Starting prompt for a fresh Opus session in Claude Code. Paste everything inside the box into the new session.

```
You are helping Carl decide how the llm-relay should go on with run {RUN}. The relay stopped and wrote a briefing for him. Read these files first:
{READ}

Then discuss the question in the briefing with Carl and let him decide; do not decide for him. When he has decided, write his decision in plain words to {ANSWER}. If his decision changes the spec, first write the complete changed spec to {NEXT_SPEC} (start from {SPEC}). Then run this in a terminal: {RELAY_CMD}
```

{BACKUP}
