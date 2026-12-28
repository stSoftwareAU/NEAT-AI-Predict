//! End-to-end runs through the public API (issues #4, #5, #6): fixture
//! archive in, prediction partitions and manifest out.

// Test-only crate: clippy.toml relaxes unwrap/expect inside #[test] functions
// only, and a failed fixture step here should panic with its message.
#![allow(clippy::unwrap_used, clippy::expect_used)]

mod common;

use std::fs;

use common::{ArchiveBuilder, CREATURE, TempDir, creature_output, row, write_creature};
use neat_ai_predict::PredictRequest;
use neat_ai_predict::output::{OutputError, PartitionIndex, RunManifest};
use neat_ai_predict::run::{RunError, run};
use serde::Deserialize;

fn request(tmp: &TempDir, b: &ArchiveBuilder, creature: &str) -> PredictRequest {
    PredictRequest {
        creature: write_creature(&tmp.0, creature),
        archive: b.fp_root.clone(),
        dataset: None,
        from: None,
        to: None,
        output: tmp.0.join("predictions"),
    }
}

fn quiet(_: &str) {}

fn read_outputs(dir: &std::path::Path, partition: &str) -> (PartitionIndex, Vec<f64>) {
    let index: PartitionIndex = serde_json::from_str(
        &fs::read_to_string(dir.join(format!("{partition}.index.json"))).unwrap(),
    )
    .unwrap();
    let bytes = fs::read(dir.join(format!("{partition}.bin"))).unwrap();
    let values = bytes
        .as_chunks::<8>()
        .0
        .iter()
        .map(|b| f64::from_le_bytes(*b))
        .collect();
    (index, values)
}

#[test]
fn every_row_is_predicted_and_written_with_provenance() {
    let tmp = TempDir::new("run");
    let mut b = ArchiveBuilder::new(&tmp.0, 3);
    let rows = [
        row("AAPL", "2021-05-03", &[0.0, 0.0, 0.0]),
        row("AMZN", "2021-05-03", &[1.0, -1.0, 0.5]),
        row("BHP", "2021-06-01", &[-0.3, 0.9, -1.0]),
    ];
    b.publish("ds1", &rows);
    let summary = run(&request(&tmp, &b, CREATURE), &quiet).unwrap();
    assert!(!summary.already_complete);

    let out = tmp.0.join("predictions");
    let manifest: RunManifest =
        serde_json::from_str(&fs::read_to_string(out.join("manifest.json")).unwrap()).unwrap();
    assert_eq!(manifest, summary.manifest);
    assert_eq!(manifest.row_count, 3);
    assert_eq!(manifest.identity.dataset_id, "ds1");
    assert_eq!(manifest.identity.observation_extension, common::EXTENSION);
    assert!(manifest.identity.creature_uuid.starts_with("sha256:"));
    assert!(manifest.refused.is_empty());
    let paths: Vec<&str> = manifest
        .partitions
        .iter()
        .map(|p| p.path.as_str())
        .collect();
    assert_eq!(paths, ["2021/05/A", "2021/06/B"]);

    let (index, values) = read_outputs(&out.join("2021/05"), "A");
    assert_eq!(index.schema, "grq.predictions.partition/1");
    assert_eq!(index.key, manifest.key);
    assert_eq!(
        index
            .rows
            .iter()
            .map(|r| r.symbol.as_str())
            .collect::<Vec<_>>(),
        ["AAPL", "AMZN"]
    );
    for (got, r) in values.iter().zip(&rows[..2]) {
        assert!((got - f64::from(creature_output(&r.values))).abs() < 1e-6);
    }
    // No staging directory is left behind.
    let leftovers: Vec<_> = fs::read_dir(&tmp.0)
        .unwrap()
        .filter_map(Result::ok)
        .filter(|e| e.file_name().to_string_lossy().contains(".partial-"))
        .collect();
    assert!(leftovers.is_empty());
}

#[test]
fn a_repeated_run_is_a_no_op_and_a_different_run_is_refused() {
    let tmp = TempDir::new("repeat");
    let mut b = ArchiveBuilder::new(&tmp.0, 3);
    b.publish("ds1", &[row("AAPL", "2021-05-03", &[0.1, 0.2, 0.3])]);
    let req = request(&tmp, &b, CREATURE);
    let first = run(&req, &quiet).unwrap();
    let again = run(&req, &quiet).unwrap();
    assert!(again.already_complete);
    assert_eq!(again.manifest, first.manifest);

    // A new snapshot is a different identity: the old output is never overwritten.
    b.publish("ds2", &[row("AAPL", "2021-05-04", &[0.1, 0.2, 0.3])]);
    let err = run(&req, &quiet).unwrap_err();
    assert!(
        matches!(err, RunError::Output(OutputError::Occupied { .. })),
        "{err}"
    );
}

#[test]
fn a_narrower_creature_runs_against_a_wider_archive() {
    let tmp = TempDir::new("narrow");
    let mut b = ArchiveBuilder::new(&tmp.0, 5);
    b.publish(
        "ds1",
        &[row("AAPL", "2021-05-03", &[1.0, -1.0, 0.5, 42.0, -42.0])],
    );
    let summary = run(&request(&tmp, &b, CREATURE), &quiet).unwrap();
    assert_eq!(summary.manifest.identity.input_count, 5);
    assert_eq!(summary.manifest.creature_input, 3);
    let (_, values) = read_outputs(&tmp.0.join("predictions/2021/05"), "A");
    assert!((values[0] - f64::from(creature_output(&[1.0, -1.0, 0.5]))).abs() < 1e-6);
}

#[test]
fn a_wider_creature_is_refused_and_leaves_no_output() {
    let tmp = TempDir::new("wide");
    let mut b = ArchiveBuilder::new(&tmp.0, 2);
    b.publish("ds1", &[row("AAPL", "2021-05-03", &[1.0, 2.0])]);
    let err = run(&request(&tmp, &b, CREATURE), &quiet).unwrap_err();
    assert!(matches!(err, RunError::Engine(_)), "{err}");
    assert!(!tmp.0.join("predictions").exists());
}

#[test]
fn a_non_finite_observation_fails_the_run_as_archive_corruption() {
    // GRQ never archives one; neat-core would clamp it into a finite,
    // plausible-looking prediction, so it must never reach the engine.
    let tmp = TempDir::new("nonfinite");
    let mut b = ArchiveBuilder::new(&tmp.0, 3);
    b.publish(
        "ds1",
        &[
            row("AAPL", "2021-05-03", &[0.0, 0.0, f32::INFINITY]),
            row("AMZN", "2021-05-03", &[0.0, 0.0, 0.5]),
        ],
    );
    let err = run(&request(&tmp, &b, CREATURE), &quiet).unwrap_err();
    let RunError::Archive(err) = err else {
        panic!("expected an archive fault, got {err}");
    };
    assert!(err.detail.contains("AAPL@2021-05-03 input[2]"), "{err}");
    assert!(!tmp.0.join("predictions").exists());
}

#[test]
fn a_corrupt_shard_fails_the_run_and_leaves_no_output() {
    let tmp = TempDir::new("corrupt");
    let mut b = ArchiveBuilder::new(&tmp.0, 3);
    b.publish("ds1", &[row("AAPL", "2021-05-03", &[0.1, 0.2, 0.3])]);
    fs::write(b.fp_root.join("2021/05/A/000000.bin"), [0u8; 12]).unwrap();
    let err = run(&request(&tmp, &b, CREATURE), &quiet).unwrap_err();
    assert!(matches!(err, RunError::Archive(_)), "{err}");
    assert!(!tmp.0.join("predictions").exists());
    let leftovers = fs::read_dir(&tmp.0)
        .unwrap()
        .filter_map(Result::ok)
        .any(|e| e.file_name().to_string_lossy().contains(".partial-"));
    assert!(!leftovers, "a failed run cleans up its staging directory");
}

const PARITY_TOLERANCE: f64 = 0.00001;

fn compare_outputs(label: &str, actual: &[f64], expected: &[f64]) -> Result<(), String> {
    if actual.len() != expected.len() {
        return Err(format!(
            "{label}: output count {}, expected {}",
            actual.len(),
            expected.len()
        ));
    }
    for (output, (&got, &want)) in actual.iter().zip(expected).enumerate() {
        if !got.is_finite() || !want.is_finite() {
            return Err(format!(
                "{label} output {output}: non-finite value: Rust {got}, TypeScript {want}"
            ));
        }
        let difference = (got - want).abs();
        if difference > PARITY_TOLERANCE {
            return Err(format!(
                "{label} output {output}: Rust {got}, TypeScript {want}, difference {difference} exceeds {PARITY_TOLERANCE}"
            ));
        }
    }
    Ok(())
}

#[derive(Deserialize)]
struct TypeScriptAnswers {
    rows: Vec<TypeScriptRow>,
}

#[derive(Deserialize)]
struct TypeScriptRow {
    symbol: String,
    date: String,
    inputs: Vec<f32>,
    outputs: Vec<f64>,
}

#[test]
fn predictions_match_stored_typescript_answers() {
    let answers: TypeScriptAnswers =
        serde_json::from_str(include_str!("fixtures/typescript-answers.json")).unwrap();
    assert!(!answers.rows.is_empty());
    let tmp = TempDir::new("typescript-parity");
    let mut archive = ArchiveBuilder::new(&tmp.0, 3);
    let rows: Vec<_> = answers
        .rows
        .iter()
        .map(|r| row(&r.symbol, &r.date, &r.inputs))
        .collect();
    archive.publish("typescript", &rows);
    let summary = run(
        &request(
            &tmp,
            &archive,
            include_str!("fixtures/typescript-creature.json"),
        ),
        &quiet,
    )
    .unwrap();
    assert_eq!(summary.manifest.row_count, answers.rows.len());
    assert_eq!(summary.manifest.identity.output_count, 2);
    assert!(summary.manifest.refused.is_empty());
    let mut compared = 0;
    for partition in &summary.manifest.partitions {
        let (index, values) = read_outputs(&tmp.0.join("predictions"), &partition.path);
        assert_eq!(values.len(), index.rows.len() * 2);
        for r in &index.rows {
            let expected = answers
                .rows
                .iter()
                .find(|e| e.symbol == r.symbol && e.date == r.date)
                .unwrap();
            assert_eq!(expected.outputs.len(), 2);
            let offset = r.row * 2;
            compare_outputs(
                &format!("{}@{}", r.symbol, r.date),
                &values[offset..offset + 2],
                &expected.outputs,
            )
            .unwrap();
            compared += 1;
        }
    }
    assert_eq!(compared, answers.rows.len());
}

#[test]
fn parity_comparison_accepts_the_boundary_and_rejects_larger_differences() {
    for delta in [0.0, 0.000005, 0.00001] {
        for sign in [-1.0, 1.0] {
            assert_eq!(compare_outputs("row", &[sign * delta], &[0.0]), Ok(()));
        }
    }
    for delta in [-0.000010001, 0.000010001] {
        let err = compare_outputs("row", &[0.0, delta], &[0.0, 0.0]).unwrap_err();
        assert!(err.starts_with("row output 1:"), "{err}");
        assert!(err.contains("exceeds 0.00001"), "{err}");
    }
}

#[test]
fn parity_comparison_rejects_non_finite_values_and_wrong_counts() {
    assert_eq!(compare_outputs("row", &[0.5], &[0.5]), Ok(()));
    for value in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        for (actual, expected) in [(value, 0.5), (0.5, value), (value, value)] {
            let err = compare_outputs("row", &[actual], &[expected]).unwrap_err();
            assert!(err.starts_with("row output 0: non-finite value"), "{err}");
        }
    }
    for actual in [vec![], vec![0.5, 0.5]] {
        let err = compare_outputs("row", &actual, &[0.5]).unwrap_err();
        assert!(err.contains("output count"), "{err}");
    }
}
