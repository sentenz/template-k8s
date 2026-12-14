# Least-Privilege Access Control Model

This model applies the Dependency-Track Project Access Control (PAC) pattern in a least-privilege way.

The design follows a simple rule:

- Role teams define permissions.
- Access teams define the scope.
- Effective access is the union of both.
- Collection projects define organisational boundaries.
- Regular projects contain the versioned SBOM-bearing releases.

- [1. Logical model](#1-logical-model)
- [2. Least-privilege role design](#2-least-privilege-role-design)
  - [2.1. Root roles](#21-root-roles)
  - [2.2. Org department roles](#22-org-department-roles)
  - [2.3. Org family roles](#23-org-family-roles)
  - [2.4. Org service roles](#24-org-service-roles)
- [3. Recommended memberships](#3-recommended-memberships)
- [4. Why this is least privilege](#4-why-this-is-least-privilege)
- [5. Important Dependency-Track caveat](#5-important-dependency-track-caveat)
- [6. Policy statement](#6-policy-statement)
- [7. Summary](#7-summary)

## 1. Logical model

```plaintext
Organisation A
│  Name: Org
│  Type: Collection Project
│  Logic: AGGREGATE_DIRECT_CHILDREN
│  ACL:
│    - team: org-portfolio-admins        -> ADMIN on Org subtree
│    - team: org-security-auditors        -> READ on Org subtree
│
├── Department / Group
│    Name: Org
│    Type: Collection Project
│    Logic: AGGREGATE_DIRECT_CHILDREN
│    ACL:
│      - team: org-admins                   -> ADMIN on Org subtree
│      - team: org-readers                  -> READ on Org subtree
│
│    └── Product / Service Family
│        Name: Flow
│        Type: Collection Project
│        Logic: AGGREGATE_DIRECT_CHILDREN
│        ACL:
│          - team: flow-admins               -> ADMIN on Flow subtree
│          - team: flow-readers              -> READ on Flow subtree
│
│        └── Product / Service
│            Name: Org
│            Type: Collection Project
│            Logic: AGGREGATE_LATEST_VERSION_CHILDREN
│            ACL:
│              - team: flow2000-maintainers    -> MAINTAIN on Org subtree
│              - team: flow2000-readers        -> READ on Org subtree
│              - team: flow2000-ci             -> BOM_UPLOAD on Org subtree
│
│            ├── Project
│            │   Name: flow-2000
│            │   Version: 1.2.0
│            │   Classifier: APPLICATION
│            │   Active: true
│            │   Latest: false
│            │   ACL: inherited from Org
│            │
│            └── Project
│                Name: flow-2000
│                Version: 1.3.0
│                Classifier: APPLICATION
│                Active: true
│                Latest: true
│                ACL: inherited from Org
```

## 2. Least-privilege role design

### 2.1. Root roles

| Team                  | Permissions                                                                                     | Scope       | Purpose                                                                   |
| --------------------- | ----------------------------------------------------------------------------------------------- | ----------- | ------------------------------------------------------------------------- |
| org-portfolio-admins  | `VIEW_PORTFOLIO`, `PORTFOLIO_MANAGEMENT_UPDATE`, `PROJECT_CREATION_UPLOAD`, `ACCESS_MANAGEMENT` | Org subtree | Manage the organisation structure, top-level inventory, and access policy |
| org-security-auditors | `VIEW_PORTFOLIO`, `VIEW_VULNERABILITY`, `VIEW_POLICY_VIOLATION`                                 | Org subtree | Read-only security oversight                                              |

### 2.2. Org department roles

| Team        | Permissions                                                                      | Scope       | Purpose                                    |
| ----------- | -------------------------------------------------------------------------------- | ----------- | ------------------------------------------ |
| org-admins  | `VIEW_PORTFOLIO`, `PORTFOLIO_MANAGEMENT_UPDATE`, `VULNERABILITY_ANALYSIS_UPDATE` | Org subtree | Manage all products and services under Org |
| org-readers | `VIEW_PORTFOLIO`, `VIEW_VULNERABILITY`                                           | Org subtree | Read-only visibility for stakeholders      |

### 2.3. Org family roles

| Team         | Permissions                                                                  | Scope        | Purpose                                   |
| ------------ | ---------------------------------------------------------------------------- | ------------ | ----------------------------------------- |
| flow-admins  | `VIEW_PORTFOLIO`, `PORTFOLIO_MANAGEMENT_UPDATE`, `POLICY_VIOLATION_ANALYSIS` | Flow subtree | Manage product families in the Flow group |
| flow-readers | `VIEW_PORTFOLIO`, `VIEW_VULNERABILITY`                                       | Flow subtree | Read-only access for related stakeholders |

### 2.4. Org service roles

| Team                 | Permissions                                                                                        | Scope       | Purpose                                                               |
| -------------------- | -------------------------------------------------------------------------------------------------- | ----------- | --------------------------------------------------------------------- |
| flow2000-maintainers | `VIEW_PORTFOLIO`, `VIEW_VULNERABILITY`, `POLICY_VIOLATION_ANALYSIS`, `PORTFOLIO_MANAGEMENT_UPDATE` | Org subtree | Own service lifecycle, vulnerability handling, and release governance |
| flow2000-readers     | `VIEW_PORTFOLIO`, `VIEW_VULNERABILITY`                                                             | Org subtree | Read-only access for developers, QA, and reviewers                    |
| flow2000-ci          | `BOM_UPLOAD`, `PROJECT_CREATION_UPLOAD`                                                            | Org subtree | Upload SBOMs and release records for Org only                         |

## 3. Recommended memberships

```plaintext
Enterprise admin:
  team: org-portfolio-admins
  access: Org

Org manager:
  team: org-admins
  access: Org

Flow owner:
  team: flow-admins
  access: Flow

Org service owner:
  team: flow2000-maintainers
  access: Org

Security reviewer:
  team: org-security-auditors
  access: Org

CI automation:
  team: flow2000-ci
  access: Org
```

## 4. Why this is least privilege

- Org admins do not automatically manage Org or Org.
- Org admins do not automatically manage Flow or Org without explicit access.
- Org owners only get rights in their own service subtree.
- CI users only have upload rights and do not receive portfolio administration rights.
- Security auditors see the relevant scope but cannot modify it.
- Readers are restricted to read-only access and cannot change project state.
- The same ACL is inherited by both `1.2.0` and `1.3.0`, preventing duplication and drift.

## 5. Important Dependency-Track caveat

Dependency-Track combines rights across memberships. A principal assigned to multiple teams receives the union of permissions across the accessible project scopes.

For example:

- a user in `flow2000-maintainers`
- and also in `flow-readers`

will receive the effective rights of both assignments, across their respective scopes.

This means:

- team names should remain purpose-specific
- identities should not be overloaded with unrelated roles
- if a person needs write access to one service and read-only access to another, use carefully isolated identities or separate access arrangements rather than one broad shared role

## 6. Policy statement

> Only central Org administrators may manage the organisation root. Org admins manage only the Org subtree. Flow admins manage only the Org family. Org maintainers manage only the Org service. CI uploaders are limited to BOM_UPLOAD on Org. Auditors are read-only within the authorised scope.

## 7. Summary

This access model keeps the hierarchy aligned with business ownership and limits each user or automation identity to the minimum scope required. Collection projects define the boundary; role teams define capability; access teams define scope; and the resulting rights remain explicit, reviewable, and easy to reason about.
