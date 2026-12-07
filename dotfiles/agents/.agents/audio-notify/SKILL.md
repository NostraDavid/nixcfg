---
name: notify
description: Speak a Dutch notification with say before asking the user a question, reporting a blocker, or handing over completed work. Apply regardless of task domain or conversation language.
---

# Audio notifications

Run the bundled command once at each user-facing handoff, with the working
directory inside the task's repository. Resolve `scripts/notify.sh` relative to
this `SKILL.md`; the shared installation is `~/.agents/audio-notify/`.

| Moment                                                                           | Command argument |
| -------------------------------------------------------------------------------- | ---------------- |
| Ask the user for information, a choice, clarification, or approval               | `question`       |
| Report that a blocker prevents further progress                               | `blocked`        |
| Deliver a completed task, such as a requested plan, analysis, or verified change | `done`           |

Every invocation, including muted ones, appends a timestamp, repository name,
and message to `$XDG_STATE_HOME/audio-notify/notifications.log`, or
`~/.local/state/audio-notify/notifications.log` when `XDG_STATE_HOME` is
unset or empty. The log stays on the machine until removed; avoid putting
sensitive details in notification messages.

For a question, run the command immediately before sending the question or
calling an input tool that may wait for a reply. A batch of questions needs one
notification. This also applies to asynchronous input tools.

For completion, finish the work and its relevant checks first, then run the
command immediately before the final handoff. A plan counts when the requested
deliverable is a plan; an internal plan during implementation does not. If the
handoff asks for a reply, use `question` alone.

When a blocker prevents further progress, run `blocked` immediately before
reporting it to the user. Name the blocker in the spoken message and explain
what is needed to continue in the written reply. If that reply also asks a
question, use `blocked` alone. Notify once per blocker, then again only if the
blocker changes.

```bash
"$HOME/.agents/audio-notify/scripts/notify.sh" question "Welke stem wil je gebruiken?"
"$HOME/.agents/audio-notify/scripts/notify.sh" blocked "De taak wacht op toegang tot de server."
"$HOME/.agents/audio-notify/scripts/notify.sh" done "Repositorynaam toegevoegd aan de meldingen."
```

Always write the spoken message in Dutch, regardless of the conversation
language. Translate any proposed message into Dutch before passing it to
`notify.sh`; `say` uses a Dutch voice and does not translate text. Keep proper
names, command names, and code identifiers unchanged.

Supply a short, task-specific message as the second argument. Use one sentence
of at most twelve words. For completion, name what was finished and,
when useful, its result or the user's next step. For a question, name the input
needed. Keep file lists, commit hashes, and technical details in the written
reply. Quote the message as one shell argument.

Choose the one command matching the event. Invoke it through the available shell
tool. Only the agent talking to the user plays notifications. Progress updates,
internal substeps, quoted questions, and subagent messages are silent. An
incomplete task does not get a completion sound; a blocked task gets `blocked`.

In a sandboxed Codex shell, request unsandboxed execution for the notification
command on the first attempt. The sandbox blocks access to the user's PipeWire
socket even when the desktop session is working. With `exec_command`, set
`sandbox_permissions` to `require_escalated` and explain that the command needs
the user's audio session. This changes no file or socket permissions.

The script speaks "biep boep", the repository name, then your message. For
example: "biep boep. nixcfg. Repositorynaam toegevoegd aan de meldingen." It
derives the repository name from the shared Git directory, so subdirectories and
sibling worktrees keep the same name. For this repository layout, `nixcfg/trunk`
and `nixcfg/codex-task` both identify `nixcfg`. Outside Git it omits the
repository name. The notification script adds the spoken prefix; keep written
replies free of this prefix. It requires an executable `say` and `timeout` on
`PATH`; a shell alias cannot be called by `timeout`. Home Manager installs the
`say` dispatcher and its eSpeak NG, MBROLA, and Piper backends under
`~/.local/bin`. `notify.sh` selects the Piper backend explicitly; it uses the
Dutch `nl_NL-pim-medium` model and keeps selected English terms in English.
Playback gets thirty seconds to finish, followed by a one-second kill grace period.
A successful command does not prove that the user heard it.

If unsandboxed execution is unavailable or rejected, or playback still fails,
report it briefly once per session and continue with the question or result. Do
not retry notifications, substitute another player, or change system permissions
to make a sound play.

Set `AGENT_NOTIFY_MUTE=1` to disable playback. An explicit request for silence
also suppresses notifications for its stated duration. The script plays each
notification at 25% of the usual level without changing the OS volume or output
device. Regular `say` calls keep their usual volume.
