use pumpkin_tracker_plugin::{
    unix_timestamp_now, write_atomic, Dimension, LiveState, PlayerSnapshot, DEFAULT_OUTPUT_PATH,
};
use std::env;
use std::path::PathBuf;

fn main() {
    let mut args = env::args().skip(1);
    let mut output_path = PathBuf::from(DEFAULT_OUTPUT_PATH);
    let mut world_path = String::from("/Users/yuki/foundry/pumpkin-server/world");

    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--output" => {
                if let Some(path) = args.next() {
                    output_path = PathBuf::from(path);
                }
            }
            "--world" => {
                if let Some(path) = args.next() {
                    world_path = path;
                }
            }
            _ => {}
        }
    }

    let state = LiveState {
        updated_at: unix_timestamp_now(),
        world_path,
        seed: 1_234_567_890_123_456_789,
        players: vec![PlayerSnapshot {
            uuid: "550e8400-e29b-41d4-a716-446655440000".to_string(),
            name: "Player1".to_string(),
            dimension: Dimension::Overworld,
            x: 0.0,
            y: 64.0,
            z: 0.0,
            yaw: 0.0,
        }],
    };

    if let Err(err) = write_atomic(&state, &output_path) {
        eprintln!("Failed to write {}: {err}", output_path.display());
        std::process::exit(1);
    }
    println!("Wrote live state to {}", output_path.display());
}
