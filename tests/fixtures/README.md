# Stored TypeScript reference

`typescript-creature.json` and the eight input rows are made up for this
repository; no production creature or market observations are used. The
forward-only creature has three inputs, a TANH hidden neuron, and IDENTITY
and LOGISTIC outputs. Rows cover zero, mixed signs, f32 rounding, saturation
and small values.

`typescript-answers.json` was generated on 2026-12-28 with Deno 2.9.9
(aarch64 Linux), using `@stsoftware/neat-ai` 7.0.48 from JSR, the version
previously pinned in `parity/deno.json`. Each input was converted to
`Float32Array` before calling `Creature.activate`; outputs were copied directly
from that call, without using Rust predictions. The package reported
`[neat-ai] running version 7.0.48` and generation exited successfully.

The public-library test in `tests/run.rs` publishes these inputs with the
shared archive fixture builder, calls `run`, and compares the written outputs
with absolute tolerance 0.00001. Cargo tests read the stored files; they do
not run Deno or download the TypeScript package.

## Generation provenance

The exact one-off generation source is below. It is retained as documentation,
not as a maintained parity harness. From the repository root, saving the source
to a temporary `.ts` file and running this command reproduces the reference:

```bash
deno run --no-config --no-lock --no-prompt \
  --allow-read=tests/fixtures --allow-write=tests/fixtures \
  --allow-net=jsr.io /tmp/generate-89.ts
```

```typescript
import { Creature } from "jsr:@stsoftware/neat-ai@7.0.48";
const creature = Creature.fromJSON(JSON.parse(Deno.readTextFileSync("tests/fixtures/typescript-creature.json")));
const inputs = [[0,0,0],[1,-1,0.5],[-0.3,0.9,-1],[0.1,0.2,0.3],[-1,1,-0.5],[8,-8,2],[-8,8,-2],[1e-7,-1e-7,0]];
const rows = inputs.map((values, i) => {
 const f32 = new Float32Array(values);
 return {symbol: "AAPL", date: `2021-05-${String(i+1).padStart(2,"0")}`, inputs: Array.from(f32), outputs: Array.from(creature.activate(f32))};
});
Deno.writeTextFileSync("tests/fixtures/typescript-answers.json", JSON.stringify({package: "@stsoftware/neat-ai", version: "7.0.48", rows},null,2)+"\n");
```

## Recorded file digests

- `typescript-creature.json` SHA-256: `ac4df6845c8972acb024ebd7422212656d93a6473d74ec06caa8778390037bb9`
- `typescript-answers.json` SHA-256: `d77bfdcfa2278534f6878a584f5b5e8797a456f5f151f36e417f9a5e536af45d`
