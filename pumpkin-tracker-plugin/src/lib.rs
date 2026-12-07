use std::fmt::Write as _;
use std::fs::{self, File};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

pub const DEFAULT_OUTPUT_PATH: &str = "/tmp/pumpkin_live_state.json";
pub const TICKS_PER_EXPORT: u64 = 20;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Dimension {
    Overworld,
    Nether,
    End,
}

impl Dimension {
    pub fn as_str(self) -> &'static str {
        match self {
            Dimension::Overworld => "overworld",
            Dimension::Nether => "nether",
            Dimension::End => "end",
        }
    }

    pub fn from_identifier(id: &str) -> Self {
        match id.to_ascii_lowercase().as_str() {
            "nether" | "the_nether" | "minecraft:the_nether" => Dimension::Nether,
            "end" | "the_end" | "minecraft:the_end" => Dimension::End,
            _ => Dimension::Overworld,
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct PlayerSnapshot {
    pub uuid: String,
    pub name: String,
    pub dimension: Dimension,
    pub x: f64,
    pub y: f64,
    pub z: f64,
    pub yaw: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct LiveState {
    pub updated_at: i64,
    pub world_path: String,
    pub seed: i64,
    pub players: Vec<PlayerSnapshot>,
}

impl LiveState {
    pub fn to_json(&self) -> String {
        let mut out = String::with_capacity(256 + self.players.len() * 160);
        out.push_str("{\n");
        let _ = writeln!(out, "  \"updated_at\": {},", self.updated_at);
        out.push_str("  \"world_path\": ");
        push_json_string(&mut out, &self.world_path);
        out.push_str(",\n");
        let _ = writeln!(out, "  \"seed\": {},", self.seed);
        out.push_str("  \"players\": [");

        if !self.players.is_empty() {
            out.push('\n');
            for (idx, player) in self.players.iter().enumerate() {
                out.push_str("    {\n");
                out.push_str("      \"uuid\": ");
                push_json_string(&mut out, &player.uuid);
                out.push_str(",\n      \"name\": ");
                push_json_string(&mut out, &player.name);
                out.push_str(",\n      \"dimension\": ");
                push_json_string(&mut out, player.dimension.as_str());
                let _ = writeln!(out, ",\n      \"x\": {},", format_json_f64(player.x));
                let _ = writeln!(out, "      \"y\": {},", format_json_f64(player.y));
                let _ = writeln!(out, "      \"z\": {},", format_json_f64(player.z));
                let _ = writeln!(out, "      \"yaw\": {}", format_json_f64(player.yaw));
                out.push_str("    }");
                if idx + 1 < self.players.len() {
                    out.push(',');
                }
                out.push('\n');
            }
            out.push_str("  ");
        }

        out.push_str("]\n}\n");
        out
    }
}

fn format_json_f64(value: f64) -> String {
    if value.is_finite() {
        let normalized = if value == 0.0 { 0.0 } else { value };
        format!("{normalized:.2}")
    } else {
        "0.0".to_string()
    }
}

fn push_json_string(out: &mut String, value: &str) {
    out.push('"');
    for ch in value.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\u{08}' => out.push_str("\\b"),
            '\u{0C}' => out.push_str("\\f"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
}

/// Computes the sibling `.tmp` path used before atomic rename.
/// For `/tmp/pumpkin_live_state.json`, this returns `/tmp/pumpkin_live_state.tmp`.
pub fn temp_path_for(output_path: &Path) -> PathBuf {
    let mut tmp = output_path.to_path_buf();
    tmp.set_extension("tmp");
    tmp
}

/// Writes `state` to a temporary file and atomically renames it to `output_path`.
pub fn write_atomic(state: &LiveState, output_path: &Path) -> io::Result<()> {
    if let Some(parent) = output_path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }

    let tmp_path = temp_path_for(output_path);
    let payload = state.to_json();

    {
        let mut file = File::create(&tmp_path)?;
        file.write_all(payload.as_bytes())?;
        file.sync_all()?;
    }

    fs::rename(&tmp_path, output_path)?;
    Ok(())
}

pub fn unix_timestamp_now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// Stateful ticker that exports live state every `export_interval_ticks` ticks (default: 20 = 1s).
#[derive(Debug, Clone)]
pub struct TrackerPlugin {
    output_path: PathBuf,
    export_interval_ticks: u64,
    tick_counter: u64,
    loaded: bool,
}

impl Default for TrackerPlugin {
    fn default() -> Self {
        Self::new(PathBuf::from(DEFAULT_OUTPUT_PATH), TICKS_PER_EXPORT)
    }
}

impl TrackerPlugin {
    pub fn new(output_path: PathBuf, export_interval_ticks: u64) -> Self {
        Self {
            output_path,
            export_interval_ticks: export_interval_ticks.max(1),
            tick_counter: 0,
            loaded: false,
        }
    }

    pub fn output_path(&self) -> &Path {
        &self.output_path
    }

    pub fn is_loaded(&self) -> bool {
        self.loaded
    }

    pub fn on_load(&mut self) {
        self.tick_counter = 0;
        self.loaded = true;
    }

    pub fn on_unload(&mut self) {
        self.loaded = false;
    }

    /// Advances one server tick. Returns `Ok(true)` when a snapshot was exported.
    pub fn on_tick<F>(&mut self, snapshot_fn: F) -> io::Result<bool>
    where
        F: FnOnce() -> LiveState,
    {
        if !self.loaded {
            return Ok(false);
        }

        self.tick_counter = self.tick_counter.wrapping_add(1);
        if self.tick_counter % self.export_interval_ticks != 0 {
            return Ok(false);
        }

        let snapshot = snapshot_fn();
        write_atomic(&snapshot, &self.output_path)?;
        Ok(true)
    }
}

// C / WASM ABI entry points for host integration.
#[no_mangle]
pub extern "C" fn pumpkin_tracker_api_version() -> u32 {
    1
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::env;

    #[test]
    fn serializes_expected_json_schema() {
        let state = LiveState {
            updated_at: 1_733_572_000,
            world_path: "/Users/yuki/foundry/pumpkin-server/world".to_string(),
            seed: 1_234_567_890_123_456_789,
            players: vec![PlayerSnapshot {
                uuid: "550e8400-e29b-41d4-a716-446655440000".to_string(),
                name: "Player\"1\\Test".to_string(),
                dimension: Dimension::Overworld,
                x: 124.5,
                y: 64.0,
                z: -310.2,
                yaw: 135.0,
            }],
        };

        let json = state.to_json();
        assert!(json.contains("\"updated_at\": 1733572000,"));
        assert!(json.contains("\"world_path\": \"/Users/yuki/foundry/pumpkin-server/world\","));
        assert!(json.contains("\"seed\": 1234567890123456789,"));
        assert!(json.contains("\"name\": \"Player\\\"1\\\\Test\","));
        assert!(json.contains("\"dimension\": \"overworld\","));
        assert!(json.contains("\"x\": 124.50,"));
        assert!(json.contains("\"z\": -310.20,"));
    }

    #[test]
    fn writes_atomically_without_leaving_tmp_file() {
        let mut dir = env::temp_dir();
        dir.push(format!("strata_plugin_test_{}", std::process::id()));
        let output = dir.join("pumpkin_live_state.json");
        let tmp = temp_path_for(&output);

        let state = LiveState {
            updated_at: 1_733_572_000,
            world_path: "/tmp/world".to_string(),
            seed: -99,
            players: vec![],
        };

        write_atomic(&state, &output).expect("atomic write should succeed");
        assert!(output.exists());
        assert!(!tmp.exists());

        let contents = fs::read_to_string(&output).expect("output should be readable");
        assert!(contents.contains("\"seed\": -99,"));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn exports_every_20_ticks() {
        let mut dir = env::temp_dir();
        dir.push(format!("strata_ticker_test_{}", std::process::id()));
        let output = dir.join("state.json");

        let mut plugin = TrackerPlugin::new(output.clone(), TICKS_PER_EXPORT);
        plugin.on_load();

        let mut exports = 0;
        for _ in 0..45 {
            let exported = plugin
                .on_tick(|| LiveState {
                    updated_at: 100,
                    world_path: "/tmp/world".to_string(),
                    seed: 42,
                    players: vec![],
                })
                .expect("tick should succeed");
            if exported {
                exports += 1;
            }
        }

        assert_eq!(exports, 2);
        let _ = fs::remove_dir_all(&dir);
    }
}
