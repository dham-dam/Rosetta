# Rosetta

**Translation Rights and Multilingual Licensing on Stacks**

Rosetta is a Clarity smart contract deployed on the Stacks blockchain that manages the full lifecycle of translation rights for literary and intellectual works. It handles source-work attribution, translator credits, territory-specific distribution terms, royalty splitting, and dispute resolution — all on-chain and without a trusted intermediary.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
  - [Actors](#actors)
  - [Fee and Royalty Model](#fee-and-royalty-model)
  - [License Lifecycle](#license-lifecycle)
- [Error Codes](#error-codes)
- [Contract Functions](#contract-functions)
  - [Translator Registration](#translator-registration)
  - [Territory Management](#territory-management)
  - [Source Work Registration](#source-work-registration)
  - [Translation License Management](#translation-license-management)
  - [Royalty Payments](#royalty-payments)
  - [Dispute Management](#dispute-management)
  - [Administrative](#administrative)
  - [Read-only Functions](#read-only-functions)
- [Installation](#installation)
- [Testing](#testing)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

Rights holders (authors or publishers) register their source works on-chain. They then grant translation licenses to licensees (publishers or distributors) for specific language-and-territory combinations. Each license records the credited translator, the royalty rate, and how royalty income is split between the rights holder and the translator. Royalty payments flow through the contract, which routes funds to all parties automatically and records every payment immutably on-chain.

---

## Features

- **Source work registry** — Register works with title, original language, metadata URI, and a default royalty rate. Rights ownership is transferable.
- **Translator profiles** — Translators self-register and maintain an on-chain profile. The contract owner may grant a platform-verified badge.
- **Territory management** — Distribution territories are registered by the contract owner using ISO 3166-1 alpha-2 codes or custom region strings.
- **Exclusive translation licenses** — One active license per work/language/territory combination enforces exclusivity at the contract level.
- **Flexible royalty model** — Royalties are defined in basis points. The royalty pool is split between the rights holder and the translator according to configurable share ratios.
- **Platform fee** — A fixed 2.5% platform fee is deducted from every gross payment and forwarded to the platform treasury.
- **License fee payments** — One-time upfront license fees are supported alongside ongoing royalty payments.
- **Pull-withdrawal for translators** — Translator royalty shares accrue on-chain and are claimed via a pull-withdrawal pattern, protecting against reentrancy.
- **Dispute mechanism** — The licensee or rights holder may raise a dispute that blocks further royalty payments until the contract owner resolves it.
- **License lifecycle controls** — Licenses can be revoked by the rights holder, or suspended and reactivated by the contract owner for compliance reasons.
- **Immutable payment records** — Every royalty payment is recorded as an indexed, append-only entry on-chain.
- **Royalty split estimator** — A read-only function lets front-ends preview the exact payment breakdown before committing a transaction.

---

## Architecture

### Actors

| Actor | Description |
|---|---|
| Contract Owner | Deployer address. Registers territories, verifies translators, resolves disputes, manages treasury address, and suspends/reactivates licenses. |
| Rights Holder | The principal who owns distribution rights to a source work. Grants licenses, transfers rights, revokes licenses, and renews expiry dates. |
| Translator | A registered principal credited on a license. Earns a share of the royalty pool, which accumulates on-chain until claimed. |
| Licensee | A publisher or distribution entity that receives translation rights for a territory. Pays license fees and submits royalty payments. |
| Platform Treasury | A configurable address that receives the 2.5% platform fee on every gross payment. Defaults to the contract owner at deployment. |

### Fee and Royalty Model

Every gross STX payment passes through the following split:

```
Platform fee    = gross * 2.5%
Royalty pool    = gross * royalty-bps / 10000
Translator cut  = royalty-pool * translator-share-bps / 10000
Rights-holder cut = royalty-pool - translator-cut
Remainder       = gross - royalty-pool - platform-fee
```

The remainder is returned to the caller (the licensee/publisher), representing their net revenue after obligations are satisfied.

**Example** — `royalty-bps = 1000` (10%), `translator-share-bps = 3000` (30%), gross = 1,000,000 micro-STX:

| Recipient | Amount (micro-STX) |
|---|---|
| Platform treasury | 25,000 (2.5%) |
| Rights holder | 70,000 (7%) |
| Translator (accrued) | 30,000 (3%) |
| Returned to caller | 875,000 (87.5%) |

### License Lifecycle

```
[grant-license] --> STATUS-ACTIVE
                        |
          +-------------+--------------+
          |                            |
   [revoke-license]            [suspend-license]
   STATUS-REVOKED               STATUS-SUSPENDED
                                       |
                              [reactivate-license]
                               STATUS-ACTIVE
```

A license with `expiry-block > 0` is treated as expired once `stacks-block-height >= expiry-block`. Expiry can be extended with `renew-license`. Passing `expiry-block = 0` makes a license perpetual.

---

## Error Codes

| Constant | Code | Meaning |
|---|---|---|
| ERR-NOT-AUTHORIZED | u100 | Caller does not have permission for this action |
| ERR-WORK-NOT-FOUND | u101 | No work registered with the given ID |
| ERR-WORK-ALREADY-EXISTS | u102 | A work with this identifier already exists |
| ERR-LICENSE-NOT-FOUND | u103 | No license registered with the given ID |
| ERR-LICENSE-ALREADY-EXISTS | u104 | An active license already exists for this work/language/territory |
| ERR-LICENSE-EXPIRED | u105 | The license has passed its expiry block |
| ERR-LICENSE-NOT-ACTIVE | u106 | The license is not in an active state |
| ERR-TERRITORY-NOT-FOUND | u107 | No territory registered with the given ID |
| ERR-TERRITORY-CONFLICT | u108 | A territory with this code is already registered |
| ERR-TRANSLATOR-NOT-FOUND | u109 | No translator registered with the given ID |
| ERR-INVALID-ROYALTY | u110 | Royalty basis points exceed the maximum allowed value |
| ERR-INVALID-LANGUAGE | u111 | Language code is invalid |
| ERR-PAYMENT-FAILED | u112 | STX transfer failed |
| ERR-WORK-SUSPENDED | u113 | The source work is inactive |
| ERR-ALREADY-REGISTERED | u114 | This principal is already registered as a translator |
| ERR-NOT-WORK-OWNER | u115 | Caller is not the rights holder of this work |
| ERR-ZERO-AMOUNT | u116 | Amount must be greater than zero |
| ERR-DISPUTE-OPEN | u117 | An open dispute is blocking this action |
| ERR-NO-DISPUTE | u118 | No open dispute exists for this license |

---

## Contract Functions

### Translator Registration

#### `register-translator`

```clarity
(register-translator (display-name (string-ascii 100)) (bio-uri (string-ascii 256)))
```

Registers the transaction sender as a translator. Each principal may only register once. Returns the assigned `translator-id` as `(ok uint)`.

| Parameter | Type | Description |
|---|---|---|
| display-name | string-ascii 100 | Public display name for the translator |
| bio-uri | string-ascii 256 | URI pointing to an off-chain biography or portfolio |

---

#### `verify-translator`

```clarity
(verify-translator (translator-id uint))
```

Marks a translator as platform-verified. Restricted to the contract owner. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| translator-id | uint | The ID of the translator to verify |

---

#### `update-translator-profile`

```clarity
(update-translator-profile (display-name (string-ascii 100)) (bio-uri (string-ascii 256)))
```

Allows a registered translator to update their own display name and bio URI. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| display-name | string-ascii 100 | Updated display name |
| bio-uri | string-ascii 256 | Updated biography URI |

---

### Territory Management

#### `register-territory`

```clarity
(register-territory (territory-code (string-ascii 10)) (territory-name (string-ascii 100)))
```

Registers a new distribution territory. Restricted to the contract owner. Territory codes are unique (ISO 3166-1 alpha-2 recommended, custom codes supported). Returns the assigned `territory-id` as `(ok uint)`.

| Parameter | Type | Description |
|---|---|---|
| territory-code | string-ascii 10 | Short unique code, e.g. `"US"`, `"EU"`, `"LATAM"` |
| territory-name | string-ascii 100 | Human-readable territory name |

---

### Source Work Registration

#### `register-work`

```clarity
(register-work (title (string-ascii 200)) (original-language (string-ascii 10)) (metadata-uri (string-ascii 256)) (base-royalty-bps uint))
```

Registers a source work on-chain. The caller becomes both the author and the initial rights holder. Returns the assigned `work-id` as `(ok uint)`.

| Parameter | Type | Description |
|---|---|---|
| title | string-ascii 200 | Title of the source work |
| original-language | string-ascii 10 | BCP-47 / ISO 639-1 language code of the original |
| metadata-uri | string-ascii 256 | URI pointing to off-chain metadata (IPFS, Arweave, etc.) |
| base-royalty-bps | uint | Default royalty rate in basis points (max 10000) |

---

#### `transfer-rights`

```clarity
(transfer-rights (work-id uint) (new-holder principal))
```

Transfers rights ownership of a work to a new principal. Only the current rights holder may call this. The work must be active. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| work-id | uint | ID of the work to transfer |
| new-holder | principal | Address of the incoming rights holder |

---

#### `update-work-metadata`

```clarity
(update-work-metadata (work-id uint) (metadata-uri (string-ascii 256)))
```

Updates the off-chain metadata URI for a registered work. Only the rights holder may call this. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| work-id | uint | ID of the work |
| metadata-uri | string-ascii 256 | New metadata URI |

---

#### `set-work-active`

```clarity
(set-work-active (work-id uint) (is-active bool))
```

Suspends or reactivates a source work. Only the rights holder may call this. Inactive works cannot have new licenses granted against them. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| work-id | uint | ID of the work |
| is-active | bool | `true` to reactivate, `false` to suspend |

---

#### `update-base-royalty`

```clarity
(update-base-royalty (work-id uint) (base-royalty-bps uint))
```

Updates the default royalty rate for a work. This does not affect existing licenses; it serves as a reference rate when negotiating new licenses. Only the rights holder may call this. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| work-id | uint | ID of the work |
| base-royalty-bps | uint | New default royalty rate in basis points (max 10000) |

---

### Translation License Management

#### `grant-license`

```clarity
(grant-license
  (work-id uint)
  (target-language (string-ascii 10))
  (translator-id uint)
  (licensee principal)
  (territory-id uint)
  (expiry-block uint)
  (license-fee-ustx uint)
  (royalty-bps uint)
  (translator-share-bps uint)
  (translation-uri (string-ascii 256)))
```

Grants a translation license. Only the rights holder of the source work may call this. Enforces one active license per work/language/territory combination. Returns the assigned `license-id` as `(ok uint)`.

| Parameter | Type | Description |
|---|---|---|
| work-id | uint | ID of the source work |
| target-language | string-ascii 10 | BCP-47 language code for the translation, e.g. `"es"`, `"zh-TW"` |
| translator-id | uint | Registered translator credited for this translation |
| licensee | principal | Publisher or distributor receiving the license |
| territory-id | uint | ID of the licensed distribution territory |
| expiry-block | uint | Block height at which the license expires; pass `u0` for perpetual |
| license-fee-ustx | uint | One-time upfront license fee in micro-STX; pass `u0` for no fee |
| royalty-bps | uint | Ongoing royalty rate in basis points (max 10000) |
| translator-share-bps | uint | Translator's share of the royalty pool in basis points (max 10000) |
| translation-uri | string-ascii 256 | URI pointing to the translated artifact or distribution manifest |

---

#### `revoke-license`

```clarity
(revoke-license (license-id uint))
```

Permanently revokes a license. Only the rights holder may call this. A revoked license cannot be reactivated. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| license-id | uint | ID of the license to revoke |

---

#### `suspend-license`

```clarity
(suspend-license (license-id uint))
```

Suspends a license for compliance or administrative reasons. Restricted to the contract owner. A suspended license blocks royalty payments but is recoverable via `reactivate-license`. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| license-id | uint | ID of the license to suspend |

---

#### `reactivate-license`

```clarity
(reactivate-license (license-id uint))
```

Reactivates a suspended license. Restricted to the contract owner. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| license-id | uint | ID of the suspended license to reactivate |

---

#### `renew-license`

```clarity
(renew-license (license-id uint) (new-expiry uint))
```

Extends or changes the expiry block of an active license. Only the rights holder may call this. Pass `new-expiry = u0` to convert a fixed-term license to a perpetual one. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| license-id | uint | ID of the license to renew |
| new-expiry | uint | New expiry block height; must be in the future, or `u0` for perpetual |

---

#### `update-translation-uri`

```clarity
(update-translation-uri (license-id uint) (translation-uri (string-ascii 256)))
```

Updates the URI pointing to the translated artifact. May be called by the rights holder or the translator credited on the license. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| license-id | uint | ID of the license to update |
| translation-uri | string-ascii 256 | New translation artifact URI |

---

### Royalty Payments

#### `pay-license-fee`

```clarity
(pay-license-fee (license-id uint))
```

Pays the one-time upfront license fee specified when the license was granted. Must be called by the licensee. The platform fee (2.5%) is deducted and the net amount is transferred to the rights holder. Returns `(ok uint)` — the net fee amount received by the rights holder.

| Parameter | Type | Description |
|---|---|---|
| license-id | uint | ID of the license whose fee is being paid |

---

#### `submit-royalty-payment`

```clarity
(submit-royalty-payment (license-id uint) (gross-amount uint))
```

Submits an ongoing royalty payment for a licensed translation. The contract deducts the platform fee and royalty pool from the gross amount, distributes funds to the rights holder immediately, accrues the translator's share for later withdrawal, and returns the remainder to the caller. Records an immutable payment entry on-chain. Returns `(ok { royalty-pool, rh-cut, translator-cut, platform-cut, remainder })`.

| Parameter | Type | Description |
|---|---|---|
| license-id | uint | ID of the active license |
| gross-amount | uint | Total gross payment in micro-STX |

---

#### `claim-translator-balance`

```clarity
(claim-translator-balance)
```

Allows a translator to withdraw their entire accrued royalty balance. Uses a pull-withdrawal pattern. Resets the on-chain balance to zero before transferring. Returns `(ok uint)` — the amount transferred.

No parameters. Caller must be a principal with an accrued balance.

---

### Dispute Management

#### `raise-dispute`

```clarity
(raise-dispute (license-id uint) (reason (string-ascii 500)))
```

Opens a dispute on an active license. Only the licensee or the rights holder may raise a dispute. Once a dispute is open, royalty payments and license fee payments are blocked until it is resolved. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| license-id | uint | ID of the disputed license |
| reason | string-ascii 500 | Plain-text description of the dispute |

---

#### `resolve-dispute`

```clarity
(resolve-dispute (license-id uint) (resolution (string-ascii 500)) (revoke bool))
```

Resolves an open dispute. Restricted to the contract owner, who acts as arbitrator. Optionally revokes the license as part of the resolution. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| license-id | uint | ID of the disputed license |
| resolution | string-ascii 500 | Plain-text resolution summary recorded on-chain |
| revoke | bool | Pass `true` to revoke the license as part of the resolution |

---

### Administrative

#### `set-platform-treasury`

```clarity
(set-platform-treasury (new-treasury principal))
```

Updates the address that receives the 2.5% platform fee on all payments. Restricted to the contract owner. Returns `(ok true)`.

| Parameter | Type | Description |
|---|---|---|
| new-treasury | principal | New treasury address |

---

### Read-only Functions

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-work` | `work-id uint` | `(optional work)` | Full record for a source work |
| `get-license` | `license-id uint` | `(optional license)` | Full record for a license |
| `get-translator` | `translator-id uint` | `(optional translator)` | Translator profile by ID |
| `get-translator-by-principal` | `wallet principal` | `(optional translator)` | Translator profile by principal address |
| `get-territory` | `territory-id uint` | `(optional territory)` | Territory record by ID |
| `get-territory-by-code` | `territory-code string-ascii 10` | `(optional territory)` | Territory record by code string |
| `get-license-for-work-language-territory` | `work-id uint`, `target-language string-ascii 10`, `territory-id uint` | `(optional license)` | Active license for a specific work/language/territory triple |
| `get-claimable-balance` | `recipient principal` | `{ amount-ustx: uint }` | Accrued but unclaimed translator balance |
| `get-dispute` | `license-id uint` | `(optional dispute)` | Dispute record for a license |
| `get-royalty-payment` | `license-id uint`, `payment-index uint` | `(optional payment)` | Specific indexed royalty payment record |
| `get-license-payment-count` | `license-id uint` | `{ count: uint }` | Total number of royalty payments made against a license |
| `get-work-license-count` | `work-id uint` | `{ count: uint }` | Number of licenses granted for a work |
| `get-rights-holder-work-count` | `rights-holder principal` | `{ count: uint }` | Number of works owned by a rights holder |
| `check-license-active` | `license-id uint` | `bool` | Returns true if the license exists, is ACTIVE, and has not expired |
| `get-platform-treasury` | — | `principal` | Current platform treasury address |
| `get-total-works` | — | `uint` | Total number of registered source works |
| `get-total-licenses` | — | `uint` | Total number of licenses ever granted |
| `get-contract-owner` | — | `principal` | Address of the contract owner |
| `estimate-royalty-split` | `license-id uint`, `gross-amount uint` | `(optional split)` | Preview payment breakdown without submitting a transaction |

#### `estimate-royalty-split` return shape

```
{
  gross:         uint,   ;; input gross amount
  royalty-pool:  uint,   ;; total royalty deducted
  rights-holder: uint,   ;; rights-holder share of royalty pool
  translator:    uint,   ;; translator share of royalty pool
  platform:      uint,   ;; platform fee
  remainder:     uint    ;; amount returned to caller
}
```

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0.0 or later
- [Node.js](https://nodejs.org/) v18 or later (optional, for test scripts)
- [Stacks CLI](https://github.com/hirosystems/stacks.js) (optional, for manual deployment)

### Clone and Initialize

```bash
git clone https://github.com/your-org/rosetta.git
cd rosetta
clarinet check
```

`clarinet check` parses and type-checks all Clarity contracts. A clean run with no errors confirms the contract is syntactically valid.

### Project Structure

```
rosetta/
  contracts/
    rosetta.clar          # Main contract
  tests/
    rosetta.test.ts       # Clarinet unit tests
  Clarinet.toml           # Project configuration
  settings/
    Devnet.toml           # Local devnet configuration
    Testnet.toml          # Testnet deployment settings
    Mainnet.toml          # Mainnet deployment settings
```

---

## Testing

Run the full test suite against a local simulated chain:

```bash
clarinet test
```

Run a specific test file:

```bash
clarinet test tests/rosetta.test.ts
```

Open the interactive Clarinet console to call functions manually:

```bash
clarinet console
```

Example console session:

```clarity
;; Register a territory
(contract-call? .rosetta register-territory "US" "United States")

;; Register a translator
(contract-call? .rosetta register-translator "Jane Doe" "ipfs://QmBio...")

;; Register a source work
(contract-call? .rosetta register-work "Don Quixote" "es" "ipfs://QmMeta..." u800)

;; Grant a translation license
(contract-call? .rosetta grant-license
  u1 "en" u1 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM
  u1 u0 u0 u1000 u3000 "ipfs://QmTranslation...")

;; Estimate royalty split before paying
(contract-call? .rosetta estimate-royalty-split u1 u1000000)
```

---

## Deployment

### Deploy to Devnet (Local)

Start a local Stacks devnet:

```bash
clarinet integrate
```

Clarinet will deploy all contracts listed in `Clarinet.toml` to the local devnet automatically. The devnet explorer is accessible at `http://localhost:8000`.

### Deploy to Testnet

1. Fund a testnet account with STX from the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. Configure `settings/Testnet.toml` with your deployer address.

3. Deploy using the Stacks CLI:

```bash
stx deploy_contract \
  contracts/rosetta.clar \
  rosetta \
  2000 \
  0 \
  <your-private-key> \
  -t
```

Or using Clarinet's deployment plan:

```bash
clarinet deployments generate --testnet
clarinet deployments apply -p deployments/default.testnet-plan.yaml
```

4. Confirm deployment by looking up the contract on the [Stacks testnet explorer](https://explorer.hiro.so/?chain=testnet).

### Deploy to Mainnet

> Audit the contract thoroughly before mainnet deployment. Ensure the deploying wallet holds sufficient STX to cover the transaction fee.

1. Configure `settings/Mainnet.toml` with your deployer address and fee settings.

2. Generate and review the mainnet deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Apply the deployment plan:

```bash
clarinet deployments apply -p deployments/default.mainnet-plan.yaml
```

4. Record the deployed contract address. The `CONTRACT-OWNER` constant is set to `tx-sender` at deployment time, so the deploying address becomes the permanent contract owner.

### Post-Deployment Setup

After deployment, the contract owner should perform initial setup in this order:

1. **Register territories** — Call `register-territory` for each distribution region you intend to support.
2. **Set platform treasury** — Call `set-platform-treasury` if royalty fees should flow to an address other than the deployer.
3. **Coordinate with rights holders** — Rights holders can now call `register-work` independently without owner involvement.
4. **Coordinate with translators** — Translators self-register via `register-translator`. The owner may call `verify-translator` to grant verified status.

---

## Security Considerations

- **Authorization checks** — Every state-changing function verifies the caller's role before executing. Rights holder functions check `is-work-rights-holder`. Owner-only functions check `is-contract-owner`. Licensee functions check `is-eq tx-sender (get licensee lic)`.
- **Reentrancy** — Translator earnings follow a pull-withdrawal pattern via `claim-translator-balance`. Balances are zeroed before the transfer to prevent double-spend.
- **Integer overflow** — All arithmetic uses basis-point denominators (10000) applied through division. Clarity's checked arithmetic prevents overflow at the language level.
- **Exclusivity enforcement** — The `license-uniqueness` map ensures only one license can exist per work/language/territory triple, preventing conflicting grants.
- **Dispute blocking** — Open disputes halt payment functions (`pay-license-fee`, `submit-royalty-payment`) to protect all parties during arbitration.
- **Contract owner trust** — The contract owner can suspend licenses, resolve disputes, and update the treasury address. Consider a multi-sig principal or a DAO-governed address for the owner role in production deployments.
- **Immutable payment history** — Royalty payment records are append-only. No function in the contract deletes or overwrites a `royalty-payments` entry.

---

## License

This project is released under the MIT License. See `LICENSE` for details.