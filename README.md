# DeFiRep

**DeFi Interaction Reputation Contract for the Stacks Blockchain**

DeFiRep is a Clarity smart contract that tracks decentralized finance (DeFi) activity for protocol participants on the Stacks blockchain. It maintains on-chain reputation scores, records DeFi interaction history, logs liquidation events, and computes dynamic risk scores that reflect each participant's historical behavior. Integrating protocols can use this data to gate access, adjust rates, or surface trust signals to end users.

---

## Table of Contents

1. [Features](#features)
2. [Technical Specifications](#technical-specifications)
3. [Installation and Setup](#installation-and-setup)
4. [Contract Functions](#contract-functions)
   - [Public Functions](#public-functions)
   - [Read-Only Functions](#read-only-functions)
5. [Deployment Guide](#deployment-guide)
6. [Security Notes](#security-notes)

---

## Features

### Participant Registration
Any Stacks principal can register as a DeFiRep participant. Registration initialises a profile with a baseline reputation score of 500 and a baseline risk score of 100.

### DeFi Interaction Recording
Authorized protocols report six categories of participant activity, each carrying a distinct reputation boost:

| Interaction Type | Type ID | Reputation Boost |
|---|---|---|
| Lend | 1 | +10 |
| Borrow | 2 | +5 |
| Repay | 3 | +15 |
| Provide Liquidity | 4 | +12 |
| Remove Liquidity | 5 | +12 |
| Swap | 6 | +3 |

Every recorded interaction is stored in an immutable on-chain log with participant address, interaction type, token amount, block height, and reporting protocol name.

### Liquidation Event Tracking
Authorized protocols report liquidation events against participants. Each liquidation deducts 75 points from the participant's reputation score and raises their computed risk score. All liquidation events are stored in a permanent on-chain log.

### Dynamic Risk Scoring
Risk scores are computed from first principles every time a participant's profile is updated, using the following formula:

```
base_risk      = INITIAL_RISK (100) + (liquidation_count * 100)
risk_reduction = (repay_count * 10) + (lend_count * 5)
final_risk     = clamp(base_risk - risk_reduction, 0, 1000)
```

This means a participant can actively reduce their risk score through responsible repayment and lending behavior, counteracting the impact of past liquidations.

### Risk Tier Classification
Participants are classified into four qualitative risk tiers based on their current risk score:

| Tier | Risk Score Range |
|---|---|
| Low | 0 - 200 |
| Medium | 201 - 500 |
| High | 501 - 800 |
| Critical | 801 - 1000 |

### Protocol Authorization Management
The contract owner can grant or revoke reporting rights to specific protocol principals. Only the contract owner and authorized protocol addresses may submit interaction and liquidation reports.

### Participant Moderation
The contract owner can ban misbehaving participants, preventing any further interactions from being recorded against their profile. Banned participants can be reinstated at any time.

### Emergency Pause
The contract owner can pause the entire protocol, halting all registrations and data submissions until the protocol is unpaused.

### Protocol-Wide Statistics
A global statistics read provides aggregate counts of total participants, total interactions, total liquidations, and the current pause state.

---

## Technical Specifications

| Property | Value |
|---|---|
| Blockchain | Stacks |
| Language | Clarity |
| Contract Version | 1.0.0 |
| Initial Reputation Score | 500 |
| Maximum Reputation Score | 1000 |
| Minimum Reputation Score | 0 |
| Initial Risk Score | 100 |
| Maximum Risk Score | 1000 |
| Minimum Risk Score | 0 |
| Liquidation Reputation Penalty | -75 |
| Liquidation Risk Gain | +100 (per event, recalculated dynamically) |
| Repay Risk Reduction | -10 per repayment |
| Lend Risk Reduction | -5 per lending action |

### Data Structures

**`participant-profiles` map**
Keyed by `principal`. Stores reputation score, risk score, per-type interaction counters, cumulative volume, registration block height, last interaction block height, active status, and ban status.

**`interaction-records` map**
Keyed by auto-incrementing `interaction-id`. Immutable log of every positive DeFi interaction.

**`liquidation-events` map**
Keyed by auto-incrementing `event-id`. Immutable log of every liquidation event, including the liquidator address.

**`authorized-protocols` map**
Keyed by `principal`. Tracks which protocol addresses have reporting rights and their display names.

### Error Codes

| Error Constant | Code | Description |
|---|---|---|
| `ERR-NOT-AUTHORIZED` | u100 | Caller lacks permission for the requested action |
| `ERR-ALREADY-REGISTERED` | u101 | Principal is already registered as a participant |
| `ERR-NOT-REGISTERED` | u102 | Target principal has not been registered |
| `ERR-INVALID-INTERACTION` | u103 | Interaction type ID is not one of the six valid values |
| `ERR-INVALID-AMOUNT` | u104 | Amount must be greater than zero |
| `ERR-PARTICIPANT-BANNED` | u105 | Target participant has been banned |
| `ERR-PROTOCOL-PAUSED` | u106 | The protocol is currently paused |

---

## Installation and Setup

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (optional, for off-chain tooling)
- A Stacks wallet with STX for deployment (mainnet/testnet only)

### Install Clarinet

```bash
# macOS (Homebrew)
brew install clarinet

# Verify installation
clarinet --version
```

For other platforms, refer to the [official Clarinet installation guide](https://docs.hiro.so/clarinet/getting-started).

### Clone and Initialise the Project

```bash
git clone <repository-url>
cd defirep

# Install any Node.js dependencies (if a package.json is present)
npm install
```

### Project Structure

```
defirep/
├── contracts/
│   └── defirep.clar          # Main contract source
├── tests/
│   └── defirep.test.ts       # Clarinet unit tests
├── Clarinet.toml             # Clarinet project configuration
└── README.md
```

### Run Tests

```bash
# Run all unit tests
clarinet test

# Run tests with verbose output
clarinet test --coverage
```

### Start a Local Development Console

```bash
clarinet console
```

Once inside the console, you can call contract functions directly:

```clarity
(contract-call? .defirep register-participant)
(contract-call? .defirep get-protocol-stats)
```

### Check Contract Syntax

```bash
clarinet check
```

---

## Contract Functions

### Public Functions

All public functions return a `response` type: `(ok ...)` on success or `(err uXXX)` on failure.

---

#### `register-participant`

```clarity
(define-public (register-participant))
```

Registers the transaction sender as a new DeFiRep participant. Initialises the participant profile with a reputation score of 500, a risk score of 100, zeroed counters, and the current block height as the registration timestamp.

**Parameters:** None.

**Authorization:** Any unregistered principal.

**Returns:** `(ok true)` on success.

**Errors:**
- `ERR-PROTOCOL-PAUSED` if the protocol is paused.
- `ERR-ALREADY-REGISTERED` if the caller is already registered.

---

#### `record-interaction`

```clarity
(define-public (record-interaction
    (participant      principal)
    (interaction-type uint)
    (amount           uint)
    (protocol         (string-ascii 64))
))
```

Records a positive DeFi interaction for a registered participant. Updates the participant's reputation score (up to a maximum of 1000), recalculates their risk score, increments the relevant interaction type counter, and appends an immutable record to the interaction log.

**Parameters:**

| Parameter | Type | Description |
|---|---|---|
| `participant` | `principal` | The Stacks address of the participant whose profile is being updated |
| `interaction-type` | `uint` | One of the six valid type IDs (1 = Lend, 2 = Borrow, 3 = Repay, 4 = Provide Liquidity, 5 = Remove Liquidity, 6 = Swap) |
| `amount` | `uint` | Token amount involved in the interaction (must be greater than zero) |
| `protocol` | `(string-ascii 64)` | Human-readable name of the reporting protocol (up to 64 ASCII characters) |

**Authorization:** Contract owner or an authorized protocol principal.

**Returns:** `(ok interaction-id)` where `interaction-id` is the auto-incremented record ID.

**Errors:**
- `ERR-PROTOCOL-PAUSED` if the protocol is paused.
- `ERR-NOT-AUTHORIZED` if the caller is not the contract owner or an authorized protocol.
- `ERR-NOT-REGISTERED` if the target participant is not registered.
- `ERR-PARTICIPANT-BANNED` if the target participant is banned.
- `ERR-INVALID-INTERACTION` if `interaction-type` is not one of the six valid values.
- `ERR-INVALID-AMOUNT` if `amount` is zero.

---

#### `record-liquidation`

```clarity
(define-public (record-liquidation
    (participant principal)
    (liquidator  principal)
    (amount      uint)
    (protocol    (string-ascii 64))
))
```

Records a liquidation event against a registered participant. Deducts 75 points from the participant's reputation score (floored at 0), increments their liquidation counter, recalculates their risk score, and appends an immutable record to the liquidation event log.

**Parameters:**

| Parameter | Type | Description |
|---|---|---|
| `participant` | `principal` | The Stacks address of the participant who was liquidated |
| `liquidator` | `principal` | The Stacks address of the entity that performed the liquidation |
| `amount` | `uint` | Token amount that was liquidated (must be greater than zero) |
| `protocol` | `(string-ascii 64)` | Human-readable name of the reporting protocol (up to 64 ASCII characters) |

**Authorization:** Contract owner or an authorized protocol principal.

**Returns:** `(ok event-id)` where `event-id` is the auto-incremented liquidation record ID.

**Errors:**
- `ERR-PROTOCOL-PAUSED` if the protocol is paused.
- `ERR-NOT-AUTHORIZED` if the caller is not the contract owner or an authorized protocol.
- `ERR-NOT-REGISTERED` if the target participant is not registered.
- `ERR-PARTICIPANT-BANNED` if the target participant is banned.
- `ERR-INVALID-AMOUNT` if `amount` is zero.

---

#### `authorize-protocol`

```clarity
(define-public (authorize-protocol (protocol principal) (name (string-ascii 64))))
```

Grants a protocol principal the right to submit interaction and liquidation reports. The `name` parameter is stored as a human-readable label for the protocol.

**Parameters:**

| Parameter | Type | Description |
|---|---|---|
| `protocol` | `principal` | The contract or wallet address to authorize |
| `name` | `(string-ascii 64)` | Display name for the protocol (up to 64 ASCII characters) |

**Authorization:** Contract owner only.

**Returns:** `(ok true)` on success.

**Errors:**
- `ERR-NOT-AUTHORIZED` if the caller is not the contract owner.

---

#### `revoke-protocol`

```clarity
(define-public (revoke-protocol (protocol principal)))
```

Revokes reporting rights from a previously authorized protocol. The protocol's entry is retained in the map but its `is-authorized` flag is set to `false` and its name is cleared.

**Parameters:**

| Parameter | Type | Description |
|---|---|---|
| `protocol` | `principal` | The address whose authorization should be revoked |

**Authorization:** Contract owner only.

**Returns:** `(ok true)` on success.

**Errors:**
- `ERR-NOT-AUTHORIZED` if the caller is not the contract owner.

---

#### `ban-participant`

```clarity
(define-public (ban-participant (participant principal)))
```

Bans a registered participant, setting their `is-banned` flag to `true` and `is-active` flag to `false`. A banned participant cannot have further interactions or liquidations recorded against their profile until reinstated.

**Parameters:**

| Parameter | Type | Description |
|---|---|---|
| `participant` | `principal` | The address of the participant to ban |

**Authorization:** Contract owner only.

**Returns:** `(ok true)` on success.

**Errors:**
- `ERR-NOT-AUTHORIZED` if the caller is not the contract owner.
- `ERR-NOT-REGISTERED` if the participant is not registered.

---

#### `unban-participant`

```clarity
(define-public (unban-participant (participant principal)))
```

Reinstates a previously banned participant, setting `is-banned` to `false` and `is-active` to `true`. The participant's existing scores and counters are preserved.

**Parameters:**

| Parameter | Type | Description |
|---|---|---|
| `participant` | `principal` | The address of the participant to reinstate |

**Authorization:** Contract owner only.

**Returns:** `(ok true)` on success.

**Errors:**
- `ERR-NOT-AUTHORIZED` if the caller is not the contract owner.
- `ERR-NOT-REGISTERED` if the participant is not registered.

---

#### `set-protocol-paused`

```clarity
(define-public (set-protocol-paused (paused bool)))
```

Sets the global pause flag for the protocol. When `paused` is `true`, all registrations and data submissions are blocked. Passing `false` resumes normal operation.

**Parameters:**

| Parameter | Type | Description |
|---|---|---|
| `paused` | `bool` | `true` to pause the protocol, `false` to unpause |

**Authorization:** Contract owner only.

**Returns:** `(ok true)` on success.

**Errors:**
- `ERR-NOT-AUTHORIZED` if the caller is not the contract owner.

---

### Read-Only Functions

Read-only functions do not modify state and do not require transaction fees.

---

#### `get-participant-profile`

```clarity
(define-read-only (get-participant-profile (participant principal)))
```

Returns the full participant profile tuple, or `none` if the principal is not registered. The profile includes reputation score, risk score, all interaction type counters, cumulative volume, registration block height, last interaction block height, active status, and ban status.

**Returns:** `(optional { reputation-score: uint, risk-score: uint, total-interactions: uint, liquidation-count: uint, lend-count: uint, borrow-count: uint, repay-count: uint, liquidity-count: uint, swap-count: uint, total-volume: uint, is-active: bool, is-banned: bool, registered-at: uint, last-interaction: uint })`

---

#### `get-reputation-score`

```clarity
(define-read-only (get-reputation-score (participant principal)))
```

Returns the participant's current reputation score (0-1000).

**Returns:** `(ok uint)` or `ERR-NOT-REGISTERED`.

---

#### `get-risk-score`

```clarity
(define-read-only (get-risk-score (participant principal)))
```

Returns the participant's current computed risk score (0-1000).

**Returns:** `(ok uint)` or `ERR-NOT-REGISTERED`.

---

#### `get-liquidation-count`

```clarity
(define-read-only (get-liquidation-count (participant principal)))
```

Returns the total number of liquidation events recorded against the participant.

**Returns:** `(ok uint)` or `ERR-NOT-REGISTERED`.

---

#### `get-risk-tier`

```clarity
(define-read-only (get-risk-tier (participant principal)))
```

Returns a qualitative risk tier label derived from the participant's current risk score.

| Return Value | Risk Score Range |
|---|---|
| `"low"` | 0 - 200 |
| `"medium"` | 201 - 500 |
| `"high"` | 501 - 800 |
| `"critical"` | 801 - 1000 |

**Returns:** `(ok (string-ascii 8))` or `ERR-NOT-REGISTERED`.

---

#### `get-interaction-record`

```clarity
(define-read-only (get-interaction-record (interaction-id uint)))
```

Fetches a single interaction record by its auto-incremented ID. Returns `none` if no record exists for the given ID.

**Returns:** `(optional { participant: principal, interaction-type: uint, amount: uint, block-height: uint, protocol: (string-ascii 64) })`

---

#### `get-liquidation-event`

```clarity
(define-read-only (get-liquidation-event (event-id uint)))
```

Fetches a single liquidation event record by its auto-incremented ID. Returns `none` if no record exists for the given ID.

**Returns:** `(optional { participant: principal, liquidator: principal, amount: uint, block-height: uint, protocol: (string-ascii 64) })`

---

#### `get-protocol-stats`

```clarity
(define-read-only (get-protocol-stats))
```

Returns aggregate statistics for the entire protocol.

**Returns:**
```clarity
{
  total-participants: uint,
  total-liquidations: uint,
  total-interactions: uint,
  is-paused:          bool
}
```

---

#### `is-protocol-authorized`

```clarity
(define-read-only (is-protocol-authorized (protocol principal)))
```

Returns `true` if the given principal is currently an authorized reporting protocol, `false` otherwise.

**Returns:** `bool`

---

#### `is-participant-registered`

```clarity
(define-read-only (is-participant-registered (participant principal)))
```

Returns `true` if the given principal has a registered participant profile, `false` otherwise.

**Returns:** `bool`

---

## Deployment Guide

### Testnet Deployment

1. **Configure your deployer wallet.**
   Add your testnet private key or mnemonic to `~/.stacks-cli/config.json` or use the Clarinet accounts configuration in `Clarinet.toml`.

2. **Fund the deployer wallet.**
   Obtain testnet STX from the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

3. **Deploy using Clarinet.**
   ```bash
   clarinet deployments apply --testnet
   ```

4. **Verify deployment.**
   Look up the contract address on the [Hiro Explorer (testnet)](https://explorer.hiro.so/?chain=testnet). Confirm the contract source matches the deployed bytecode.

5. **Authorize your first protocol.**
   Using the deployer wallet, call `authorize-protocol` with the principal address of the protocol that will be submitting reports:
   ```clarity
   (contract-call? 'ST1XXXX...YYYY.defirep authorize-protocol 'ST1AAAA...BBBB "MyLendingProtocol")
   ```

### Mainnet Deployment

1. **Audit the contract thoroughly** before deploying to mainnet. See the [Security Notes](#security-notes) section.

2. **Fund the deployer wallet** with sufficient STX to cover the deployment transaction fee.

3. **Deploy using Clarinet.**
   ```bash
   clarinet deployments apply --mainnet
   ```

4. **Record the deployed contract address** and update all off-chain integrations.

5. **Do not authorize any protocol principals** until you have verified that those contracts are themselves audited and production-ready.

### Post-Deployment Checklist

- [ ] Verify contract source on Hiro Explorer
- [ ] Confirm `CONTRACT-OWNER` resolves to the intended deployer address
- [ ] Test `register-participant` from a non-owner address
- [ ] Authorize at least one protocol and confirm `is-protocol-authorized` returns `true`
- [ ] Record a test interaction and confirm profile updates are correct
- [ ] Record a test liquidation and verify risk/reputation score changes
- [ ] Verify `get-protocol-stats` returns expected initial values

---

## Security Notes

### Contract Owner Key Management
The `CONTRACT-OWNER` constant is set to `tx-sender` at deployment time and cannot be changed after deployment. Loss of the deployer private key means permanent loss of admin functions including protocol authorization, participant moderation, and emergency pause. Secure the deployer key accordingly, and consider deploying via a multisig wallet if your infrastructure supports it.

### No Owner Transfer Mechanism
There is no function to transfer contract ownership. If the contract owner key is compromised or lost, admin capabilities cannot be recovered or reassigned. Plan key rotation procedures before deploying to mainnet.

### Authorized Protocol Trust
Any principal granted authorization via `authorize-protocol` can record arbitrary interaction and liquidation data for any registered participant. Only authorize protocol addresses that you control and have audited. A malicious or compromised authorized protocol can arbitrarily inflate or deflate any participant's reputation and risk scores.

### Immutable Event Logs
Entries in `interaction-records` and `liquidation-events` are append-only and cannot be deleted or modified. Ensure that authorized protocols validate all data before submitting reports, since erroneous records cannot be corrected.

### No Cooldown or Rate Limiting
There is no rate limiting on the number of interactions or liquidations that can be submitted for a single participant within a given timeframe. Authorized protocols should implement their own submission controls to prevent score manipulation through rapid repeated calls.

### Integer Arithmetic
All arithmetic uses the `safe-add` and `safe-sub` private helpers which clamp results to defined bounds (`MIN-RISK`/`MAX-RISK` and `MIN-REPUTATION`/`MAX-REPUTATION`), preventing unsigned integer overflow and underflow at the Clarity level. The risk recalculation formula uses intermediate multiplication; ensure that extremely large liquidation counts or interaction counts do not produce intermediate values that exceed Clarity's `uint` maximum (`u340282366920938463463374607431768211455`). In practice, this limit is unreachable under normal protocol usage.

### Protocol Pause as Circuit Breaker
The `set-protocol-paused` function provides an emergency stop. If a vulnerability or anomalous behavior is detected, pause the protocol immediately and assess before resuming.

### No STX or Token Transfers
This contract does not hold, transfer, or approve any STX or SIP-010 tokens. It is a pure data-tracking contract. There is no treasury or asset custody risk within this contract itself.

### Auditing Recommendation
Before mainnet deployment, the contract should be reviewed by an independent Clarity security auditor. Pay particular attention to the authorization model, the risk score calculation logic, and the conditions under which profiles can be updated by external callers.
