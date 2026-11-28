# Feature: {{title}}

<One paragraph: the capability in the user's words, and who relies on it.>

```gherkin
Feature: {{title}}
  # One scenario per behaviour. The tag is its id: `ant spec next-id {{slug}}`.
  # Tests name the id they cover (@S-{{slug}}-001 in a comment or string).
  #
  # @S-{{slug}}-001
  # Scenario: <one concrete behaviour>
  #   Given <concrete starting state>
  #   When  <concrete action with concrete input>
  #   Then  <concrete observable outcome, exact values>
```

## Must NOT
<- @N-{{slug}}-001 an invariant that has to survive every change>

## Revisions
- {{date}} · created · decision: none -- {{reason}}
