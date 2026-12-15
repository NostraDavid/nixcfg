# Forgejo issue sidebar

Review the sidebar separately from the description. For each issue show a
compact **field | current → proposed | reason** preview. Group fields that stay
unchanged. Distinguish **empty**, **unknown** and **not applicable**. Never turn
a failed lookup into permission to overwrite a value.

## Inspect

Use the qualified `repo` and numeric `id` from the target. For an existing
issue, capture the current state before proposing a change. For new issues,
include automatic template effects, then check what Forgejo actually applied.
For offline drafts use only supplied facts and local conventions. For live
checks run `fj` calls serially to avoid competing OAuth refreshes.

```sh
fj repo labels "$repo" view
fj org label list -H forgejo.powerlan.empire "$owner"
fj milestone search -r "$repo" --state open
```

Use the organization command only for an organization owner. For an existing
issue, also inspect:

```sh
fj issue view "$repo#$id"
fj issue view "$repo#$id" assignees
fj issue depend list "$repo#$id"
fj issue block list "$repo#$id"
```

`fj` 0.7 does not show the entire sidebar. When available, use an authorized
Forgejo API client or the issue page to complete the inventory. On the personal
host, `GET /api/v1/repos/{owner}/{repo}/issues/{index}` includes `ref`,
`labels`, `milestone`, `assignees` and `due_date`, **not** project membership.
Check eligible users via `GET /api/v1/repos/{owner}/{repo}/assignees`. Respect
pagination. Never extract credentials from `fj` or browser profiles.

## Decide what belongs

- **Branch or tag:** link a verified branch or tag only when it scopes the work
  to that revision. The checkout branch and default branch are not evidence.
- **Labels:** match the type, component and explicit priority to exact active
  repository or organization labels. Check exclusive scopes and name collisions.
  Show any displaced label as a removal. If no suitable labels exist, propose a
  minimal set of lowercase names separately, marked **not yet created**.
- **Origin:** propose `origin/ai` when AI generated the issue content, including
  tickets you draft from a conversation or plan. Human review does not change
  that origin. Formatting, editing or submitting a human-written issue does not
  qualify. Leave human authorship implicit; do not infer origin from the account
  or retroactively label existing issues without a request.
- **Milestone:** choose an existing open release or delivery goal only when the
  ticket belongs to it. A date by itself is not a milestone.
- **Projects:** verify the board, owner and intended column. A repository is not
  a board. Check existing membership before adding or moving a card.
- **Assignees:** propose eligible accounts with evidence of responsibility.
  Neither the author, a participant nor the signed-in user is automatically
  responsible. Ask when ownership is unclear.
- **Due date:** propose an explicit completion date in `YYYY-MM-DD`. Distinguish
  a target date from a hard cutoff or expiry. Show both when relevant and ask
  which date to use if ambiguous. Preserve any exact time and time zone in the
  text; the sidebar displays a calendar day.
- **Dependencies:** link only genuine blockers. Verify both issue identities,
  direction and absence of cycles. Show `A waits for B` and the inverse effect
  on B. Related work, parents and runbooks are not automatically blockers.

Do not create labels, milestones, boards, branches or additional issues as a
side effect. Ask separately for missing resources, including their scope. Leave
participants, notifications, time tracking and issue controls alone.

## Apply only approved differences

Re-read the affected fields before writing. Skip existing matches, preserve
unrelated values, and stop on conflicting edits. Apply one change at a time and
verify it before continuing. Use only the applicable commands:

```sh
fj issue edit "$repo#$id" labels --add "$label"
fj issue edit "$repo#$id" milestone "$milestone_id"
fj issue assign "$repo#$id" "$login"
fj issue depend add "$repo#$id" "$blocker_repo#$blocker_id"
```

Here `id` waits for `blocker_id`. Use the verified milestone ID, not a fuzzy
title match. Set it after creation because `fj` 0.7 ignores `--milestone`
without a template. Repeat the relevant reads above, including both ends of a
dependency. Check the milestone by ID via the API or issue page. A successful
CLI exit alone does not prove a label or assignment took effect.

For **due date** and **branch/tag**, `fj` 0.7 has no edit command. With an
authorized API client, `PATCH` the issue endpoint above with only the approved
field. Never send a complete issue object or nulls for untouched fields.

- Set `due_date` to an RFC 3339 timestamp with the intended day's local UTC
  offset. Forgejo normalizes it to the end of that day. Verify the calendar date
  in the same time zone, not raw timestamp equality.
- Set `ref` to the verified `refs/heads/<branch>` or `refs/tags/<tag>`. Check
  existence first: Forgejo can store arbitrary text. Verify the exact ref on
  readback.

For **projects**, the personal Forgejo 15 API exposes no project route. Use the
authorized web interface and check the board after the change. If the required
access is unavailable, give the issue link, exact field and intended value as a
manual step. Report it as pending, not completed.
