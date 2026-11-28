# Feature: image-scan

A container ships what its base and its build installed, and much of that is in no manifest a dependency audit reads. So a repo that builds images scans each image before it ships, and lints its Dockerfiles for the installs that bypass manifests. Who relies on it: whoever deploys a container.

Scanner: OSV-Scanner (must have); Grype + Syft (accepted alternative); Trivy (optional, slower, broader). Declared in checks.tsv as image-scan on deploy.

```gherkin
Feature: image-scan
  @S-image-scan-001
  Scenario: an inline language install with a version is a warning
    Given a Dockerfile RUN line "pip install x==1.2" or "npm install x@1.2" (not -r / ci / a lockfile)
    When  the kit's scripts/dockerfile-lint.sh runs over the tracked Dockerfiles (bash and awk only, like the rest of the kit)
    Then  it warns naming file:line and the package: pinned, but outside every manifest, so only the image scan sees it

  @S-image-scan-002
  Scenario: an inline language install without a version is an error
    Given "pip install x" or "npm install x" with no version
    Then  the lint fails naming file:line and the package

  @S-image-scan-003
  Scenario: OS packages are not flagged
    Given apt-get / apk / dnf installs
    Then  the lint says nothing about them; the scan reports them and the remedy is a digest-pinned base or an upgrade step

  @S-image-scan-004
  Scenario: an end-of-life runtime is an error
    Given a FROM line whose runtime major is past its end of life in the kit's dated table (python, node, ruby; a runtime the table does not list is not judged)
    Then  the lint fails naming file:line, the runtime and the date it ended

  @S-image-scan-005
  Scenario: a floating tag is rebuilt fresh
    Given a FROM or "docker run" image with a floating tag (latest, or no tag) in a tracked Dockerfile or script
    Then  the lint warns, and fails when a build of it has no --pull
```

## Must NOT
- @N-image-scan-001 the lint never passes a tree where it found no Dockerfile to read while checks.tsv declares one

## Revisions
- 2026-10-23 · created · decision: none -- the operator required image scanning in CI/CD (OSV must-have) and a Dockerfile lint (warning when pinned inline, error when unpinned) (2026-10-23)
- 2026-11-28 · moved with the plugin into its own repository (specs/features); examples and notes that named the authoring repo now name none · decision: none -- the plugin left the repo it was written in, and its specs travel with its code and tests
