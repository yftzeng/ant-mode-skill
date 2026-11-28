# Feature: post-deploy

`ant post-deploy` checks a deploy after it lands: the commit the service reports is the one that was shipped, and the repo's own post-deploy check passes against it. A gate before the deploy proves the code; this proves what is running. Who relies on it: whoever deploys, and the agent that says "deployed" -- a claim this command turns into a verdict.

```gherkin
Feature: post-deploy
  @S-post-deploy-001
  Scenario: the deployed commit is the one shipped, and the check passes
    Given deployed_sha_cmd= prints the deployed commit and post_deploy= names the repo's check in .ant/config
    When  ant post-deploy runs with HEAD deployed
    Then  it runs the check with EXPECT_SHA set to the full HEAD commit, writes its output to post-deploy.log under the logs directory, prints the check's last line, and ends "ant post-deploy: PASS (deployed <short sha>; post_deploy rc=0)"
    And   --expect <sha> checks that commit instead of HEAD; any other argument fails

  @S-post-deploy-002
  Scenario: another commit deployed is not a pass
    Given the service reports a commit other than the expected one
    Then  it fails naming both, and the check does not run

  @S-post-deploy-003
  Scenario: a deploy nothing can read or check fails
    Given no deployed_sha_cmd, or one that prints nothing, or something that is not a commit id (7-40 hex: "dev", "HEAD", a tag, a branch, "null"), or a commit not in this clone, or no post_deploy
    Then  it fails and names which; nothing is assumed deployed or checked

  @S-post-deploy-004
  Scenario: a failing check fails the run and shows why
    Given the post_deploy check exits non-zero
    Then  the run fails with its exit status and prints every failing line of its log (✗, FAIL, ERROR) and its last line

  @S-post-deploy-005
  Scenario: doctor names an empty slot
    Given a repo with no deployed_sha_cmd or no post_deploy
    Then  ant doctor lists each as a notice ("-"), not a problem: a repo with no deploy has nothing to set

  @S-post-deploy-006
  Scenario: a deploy that has not flipped yet is waited for
    Given deployed_wait=<seconds> in .ant/config and the service still reports the previous commit
    Then  it reads the deployed commit again every 3 seconds until it is the expected one or the wait runs out, then fails naming both and the seconds waited; with no deployed_wait it reads once
    And   inside the wait an empty or non-commit answer (a refused connection, a 502 mid-flip) is "not yet"; when the wait runs out the last reason is reported
```

## Must NOT
- @N-post-deploy-001 a deploy is never reported as checked when the deployed commit could not be read or does not match

## Revisions
- 2026-10-23 · created · decision: none -- no feature covers what happens after a deploy; ant stale reads the deployed commit but nothing checks a deploy against the commit it shipped
- 2026-10-23 · +S-post-deploy-001..005 +N-post-deploy-001 · decision: none -- step 2 of the agreed plan (route inventory, post-deploy slot, anonymous sweep)
- 2026-10-23 · ~S-post-deploy-001 ~S-post-deploy-003 +S-post-deploy-006 · tier 3 review (fable) · decision: none -- a ref name ("dev" from an unstamped /api/info) passed as a commit; deploy-chain's smoke stage now goes through ant post-deploy, which must wait for the flip as prod-smoke did
- 2026-10-23 · ~S-post-deploy-004 ~S-post-deploy-006 · tier 3 review (sonnet) · decision: none -- a mid-flip 502 failed at once instead of waiting; a failure early in a long check fell outside the printed tail
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
