#![forbid(unsafe_code)]

//! Pure, deterministic M2 core. This crate performs no I/O and owns no platform handles.

use std::collections::{BTreeMap, BTreeSet};

use chrono::{Datelike, TimeZone, Timelike};
use chrono_tz::Tz;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use sha2::{Digest, Sha256};
use thiserror::Error;
use uuid::Uuid;

pub const CORE_API_VERSION: u32 = 1;
pub const PREPARATION_INPUT_VERSION: u32 = 1;
pub const REQUIRED_OBSERVATIONS_VERSION: u32 = 1;
pub const MATERIALIZATION_INPUT_VERSION: u32 = 1;
pub const ARTIFACT_PLAN_VERSION: u32 = 1;
pub const CORE_VERSION: &str = "0.1.0-alpha.1";
pub const RENDERER_REVISION: &str = "swift-legacy-m0";
pub const PROFILE_ID: &str = "apple-parity-v1";
pub const PROFILE_VERSION: u32 = 1;
pub const MAX_CONTROL_BYTES: usize = 1_048_576;
pub const MAX_CHUNK_BYTES: usize = 1_048_576;
pub const MAX_AGGREGATE_BYTES: u64 = 268_435_456;
pub const MAX_PREPARED_CHUNK_SEQUENCE: u32 = 262_143;
pub const TOOLCHAIN_MANIFEST_SHA256: &str = env!("VOX_TOOLCHAIN_MANIFEST_SHA256");
pub const SOURCE_REVISION: &str = env!("VOX_CORE_SOURCE_REVISION");
const ZERO_HASH: &str = "0000000000000000000000000000000000000000000000000000000000000000";
const UUID_NAMESPACE: Uuid = Uuid::from_bytes([
    0x8c, 0x7f, 0x8d, 0x7e, 0x4f, 0x61, 0x5d, 0x92, 0xa9, 0x4a, 0x3b, 0x9e, 0x6c, 0xc8, 0xe4, 0x15,
]);

#[derive(Clone, Copy, Debug, Eq, Error, PartialEq)]
pub enum CoreError {
    #[error("control input exceeds the size limit")]
    ControlTooLarge,
    #[error("control input is invalid")]
    InvalidControl,
    #[error("a string exceeds its contract bound")]
    StringTooLarge,
    #[error("an array exceeds its contract bound")]
    ArrayTooLarge,
    #[error("an integer is outside its contract bound")]
    IntegerOutOfRange,
    #[error("an enum value is outside its contract")]
    InvalidEnum,
    #[error("a hash is outside its contract")]
    InvalidHash,
    #[error("control input contains an unknown field")]
    UnknownField,
    #[error("control input is not canonical")]
    NonCanonicalControl,
    #[error("core API version is unsupported")]
    UnsupportedCoreApi,
    #[error("preparation input version is unsupported")]
    UnsupportedPreparationInput,
    #[error("required observations version is unsupported")]
    UnsupportedRequiredObservations,
    #[error("materialization input version is unsupported")]
    UnsupportedMaterializationInput,
    #[error("artifact plan version is unsupported")]
    UnsupportedArtifactPlan,
    #[error("renderer is unsupported")]
    UnsupportedRenderer,
    #[error("profile is unsupported")]
    UnsupportedProfile,
    #[error("operation is unsupported")]
    UnsupportedOperation,
    #[error("model is unsupported")]
    UnsupportedModel,
    #[error("toolchain manifest does not match")]
    ToolchainManifestMismatch,
    #[error("request identity does not match")]
    RequestMismatch,
    #[error("snapshot does not match")]
    SnapshotMismatch,
    #[error("observation list does not match")]
    ObservationMismatch,
    #[error("observation stream is invalid")]
    InvalidObservationStream,
    #[error("observation sequence is invalid")]
    ObservationSequence,
    #[error("chunk exceeds the size limit")]
    ChunkTooLarge,
    #[error("prepared chunk sequence exceeds the contract limit")]
    PreparedChunkSequenceOutOfRange,
    #[error("aggregate input exceeds the size limit")]
    AggregateTooLarge,
    #[error("session input is incomplete")]
    Incomplete,
    #[error("output descriptor does not match")]
    DescriptorMismatch,
    #[error("drained artifact does not match")]
    DrainedHashMismatch,
    #[error("path plan is invalid")]
    InvalidPath,
    #[error("path collision policy is unsupported")]
    UnsupportedCollisionSemantics,
    #[error("rendering failed validation")]
    InvalidRendering,
    #[error("session is terminal")]
    SessionTerminal,
    #[error("session was cancelled")]
    Cancelled,
    #[error("serialization failed")]
    Serialization,
    #[error("target heading was not found")]
    HeadingNotFound,
}

impl CoreError {
    pub const fn code(self) -> &'static str {
        match self {
            Self::ControlTooLarge => "controlTooLarge",
            Self::InvalidControl => "invalidControl",
            Self::StringTooLarge => "stringTooLarge",
            Self::ArrayTooLarge => "arrayTooLarge",
            Self::IntegerOutOfRange => "integerOutOfRange",
            Self::InvalidEnum => "invalidEnum",
            Self::InvalidHash => "invalidHash",
            Self::UnknownField => "unknownField",
            Self::NonCanonicalControl => "nonCanonicalControl",
            Self::UnsupportedCoreApi => "unsupportedCoreAPI",
            Self::UnsupportedPreparationInput => "unsupportedPreparationInput",
            Self::UnsupportedRequiredObservations => "unsupportedRequiredObservations",
            Self::UnsupportedMaterializationInput => "unsupportedMaterializationInput",
            Self::UnsupportedArtifactPlan => "unsupportedArtifactPlan",
            Self::UnsupportedRenderer => "unsupportedRenderer",
            Self::UnsupportedProfile => "unsupportedProfile",
            Self::UnsupportedOperation => "unsupportedOperation",
            Self::UnsupportedModel => "unsupportedModel",
            Self::ToolchainManifestMismatch => "toolchainManifestMismatch",
            Self::RequestMismatch => "requestMismatch",
            Self::SnapshotMismatch => "snapshotMismatch",
            Self::ObservationMismatch => "observationMismatch",
            Self::InvalidObservationStream => "invalidObservationStream",
            Self::ObservationSequence => "observationSequence",
            Self::ChunkTooLarge => "chunkTooLarge",
            Self::PreparedChunkSequenceOutOfRange => "preparedChunkSequenceOutOfRange",
            Self::AggregateTooLarge => "aggregateTooLarge",
            Self::Incomplete => "incomplete",
            Self::DescriptorMismatch => "descriptorMismatch",
            Self::DrainedHashMismatch => "drainedHashMismatch",
            Self::InvalidPath => "invalidPath",
            Self::UnsupportedCollisionSemantics => "unsupportedCollisionSemantics",
            Self::InvalidRendering => "invalidRendering",
            Self::SessionTerminal => "sessionTerminal",
            Self::Cancelled => "cancelled",
            Self::Serialization => "serialization",
            Self::HeadingNotFound => "headingNotFound",
        }
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BuildInfo {
    pub kind: &'static str,
    #[serde(rename = "coreAPIVersion")]
    pub core_api_version: u32,
    pub core_version: &'static str,
    pub source_revision: &'static str,
    pub build_configuration: &'static str,
    pub toolchain_manifest_sha256: &'static str,
    pub supported_operations: [&'static str; 1],
    #[serde(rename = "supportedProfileIDs")]
    pub supported_profile_ids: [&'static str; 1],
}

pub const fn build_info() -> BuildInfo {
    BuildInfo {
        kind: "buildInfo",
        core_api_version: CORE_API_VERSION,
        core_version: CORE_VERSION,
        source_revision: SOURCE_REVISION,
        build_configuration: if cfg!(debug_assertions) {
            "debug"
        } else {
            "release"
        },
        toolchain_manifest_sha256: TOOLCHAIN_MANIFEST_SHA256,
        supported_operations: ["newNoteTextLink"],
        supported_profile_ids: [PROFILE_ID],
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Versions {
    #[serde(rename = "coreAPIVersion")]
    pub core_api_version: u32,
    pub capture_preparation_input_version: u32,
    pub required_observations_version: u32,
    pub capture_materialization_input_version: u32,
    pub artifact_plan_version: u32,
    pub renderer_revision: String,
    #[serde(rename = "profileID")]
    pub profile_id: String,
    pub profile_version: u32,
    #[serde(rename = "toolchainManifestSHA256")]
    pub toolchain_manifest_sha256: String,
}

#[derive(Clone, Debug, Eq, PartialEq, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ReadinessRequest {
    pub kind: String,
    pub operation: String,
    pub versions: Versions,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReadinessResult {
    pub kind: &'static str,
    pub status: &'static str,
    pub session_permitted: bool,
    pub mismatch_codes: Vec<&'static str>,
}

pub fn readiness(bytes: &[u8]) -> Result<ReadinessResult, CoreError> {
    let request: ReadinessRequest = parse_control(bytes)?;
    if request.kind != "expectedVersions" {
        return Err(CoreError::InvalidControl);
    }
    let mut mismatches = Vec::new();
    if request.operation != "newNoteTextLink" {
        mismatches.push("unsupportedOperation");
    }
    let versions = request.versions;
    if versions.core_api_version != CORE_API_VERSION {
        mismatches.push("unsupportedCoreAPI");
    }
    if versions.capture_preparation_input_version != PREPARATION_INPUT_VERSION {
        mismatches.push("unsupportedPreparationInput");
    }
    if versions.required_observations_version != REQUIRED_OBSERVATIONS_VERSION {
        mismatches.push("unsupportedRequiredObservations");
    }
    if versions.capture_materialization_input_version != MATERIALIZATION_INPUT_VERSION {
        mismatches.push("unsupportedMaterializationInput");
    }
    if versions.artifact_plan_version != ARTIFACT_PLAN_VERSION {
        mismatches.push("unsupportedArtifactPlan");
    }
    if versions.renderer_revision != RENDERER_REVISION {
        mismatches.push("unsupportedRenderer");
    }
    if versions.profile_id != PROFILE_ID || versions.profile_version != PROFILE_VERSION {
        mismatches.push("unsupportedProfile");
    }
    if versions.toolchain_manifest_sha256 != TOOLCHAIN_MANIFEST_SHA256 {
        mismatches.push("toolchainManifestMismatch");
    }
    let ready = mismatches.is_empty();
    Ok(ReadinessResult {
        kind: "readinessResult",
        status: if ready { "ready" } else { "incompatible" },
        session_permitted: ready,
        mismatch_codes: mismatches,
    })
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Pins {
    pub core_version: String,
    pub renderer_revision: String,
    #[serde(rename = "profileID")]
    pub profile_id: String,
    pub profile_version: u32,
    #[serde(rename = "modelProfileID")]
    pub model_profile_id: Option<String>,
    pub model_revision: Option<String>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(tag = "kind", rename_all_fields = "camelCase", deny_unknown_fields)]
pub enum Payload {
    #[serde(rename = "text")]
    Text { id: Uuid, text: String },
    #[serde(rename = "link")]
    Link {
        id: Uuid,
        url: String,
        label: String,
    },
    #[serde(rename = "asset")]
    Asset {
        id: Uuid,
        #[serde(rename = "sourceID")]
        source_id: Uuid,
        media_type: String,
        length: u64,
        sha256: String,
        safe_extension: String,
        original_name_policy: String,
    },
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct RoutePolicy {
    pub logical_folder: Vec<String>,
    pub note_name_template: String,
    pub extension_policy: String,
    pub collision_policy: String,
    pub attachment_folder: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub entry_prefix: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub entry_suffix: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rolling_period: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub placement: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub heading_title: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub heading_level: Option<u8>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub missing_heading_behavior: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub heading_position: Option<String>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct OrderedField {
    pub name: String,
    pub value: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct TranscriptProperty {
    pub name: String,
    pub value: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct MetadataPolicy {
    pub frontmatter_mode: String,
    pub ordered_fields: Vec<OrderedField>,
    pub template_policy: String,
    pub line_ending: String,
    pub final_newline: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scope: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub transcript_property: Option<TranscriptProperty>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct DestinationPolicy {
    pub capability_reference: String,
    pub capability_class: String,
    pub expected_case_sensitivity: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Preset {
    pub id: Uuid,
    pub revision: u64,
    pub snapshot_hash: String,
    pub template_freeze_point: String,
    pub retry_marker_policy: String,
    pub route_policy: RoutePolicy,
    pub metadata_policy: MetadataPolicy,
    pub destination_policy: DestinationPolicy,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub location_policy: Option<LocationPolicy>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct LocationPolicy {
    pub is_enabled: bool,
    pub metadata_output_enabled: bool,
    pub precision: String,
    pub output_mode: String,
    #[serde(default = "default_location_structured_fields")]
    pub structured_fields: Vec<LocationStructuredField>,
    pub collection_key: String,
    pub advanced_template: String,
    #[serde(default = "default_location_label_lookup_class")]
    pub label_lookup_class: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub label_consent_version: Option<u32>,
}

fn default_location_label_lookup_class() -> String {
    "none".to_owned()
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct LocationStructuredField {
    pub field: String,
    pub output_key: String,
}

fn default_location_structured_fields() -> Vec<LocationStructuredField> {
    [
        "coordinates",
        "place",
        "appleMapsURL",
        "timestamp",
        "source",
        "id",
    ]
    .into_iter()
    .map(|field| LocationStructuredField {
        field: field.to_owned(),
        output_key: field.to_owned(),
    })
    .collect()
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct LocationSnapshot {
    pub latitude_e6: i64,
    pub longitude_e6: i64,
    pub accuracy_millimeters: Option<u64>,
    pub captured_at_epoch_milliseconds: i64,
    pub precision: String,
    pub source: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub label: Option<LocationLabel>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct LocationLabel {
    pub place: Option<String>,
    pub city: Option<String>,
    pub region: Option<String>,
    pub country: Option<String>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct LocationLabelObservation {
    pub requested: bool,
    pub lookup_class: String,
    pub consent_version: Option<u32>,
    pub outcome: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Invocation {
    pub sequence: u64,
    #[serde(rename = "originRecordingID")]
    pub origin_recording_id: Option<Uuid>,
    pub location_outcome: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub location_attempted_at_epoch_milliseconds: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub location_unavailable_reason: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub location_label_observation: Option<LocationLabelObservation>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub location_snapshot: Option<LocationSnapshot>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct PreparationInput {
    pub contract_version: u32,
    #[serde(rename = "requestID")]
    pub request_id: Uuid,
    pub capture_source: String,
    pub created_at_epoch_milliseconds: i64,
    pub timezone: String,
    pub calendar: String,
    pub locale: String,
    pub operation: String,
    pub pins: Pins,
    pub payloads: Vec<Payload>,
    pub preset: Preset,
    pub invocation: Invocation,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct SessionPolicy {
    pub maximum_chunk_bytes: u64,
    pub maximum_aggregate_observation_bytes: u64,
    pub input_ordering: String,
    pub single_seal: bool,
    pub single_finalize: bool,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(tag = "kind", rename_all_fields = "camelCase", deny_unknown_fields)]
pub enum ObservationResult {
    #[serde(rename = "candidateOccupancy")]
    CandidateOccupancy {
        #[serde(rename = "observationID")]
        observation_id: Uuid,
        status: String,
        logical_paths: Vec<Vec<String>>,
        ordered_set_hash: String,
    },
    #[serde(rename = "frozenTemplate")]
    FrozenTemplate {
        #[serde(rename = "observationID")]
        observation_id: Uuid,
        status: String,
        length: u64,
        sha256: String,
        #[serde(rename = "byteStreamID")]
        byte_stream_id: Option<Uuid>,
    },
    #[serde(rename = "existingNote")]
    ExistingNote {
        #[serde(rename = "observationID")]
        observation_id: Uuid,
        status: String,
        logical_path: Vec<String>,
        length: u64,
        sha256: String,
        #[serde(rename = "byteStreamID")]
        byte_stream_id: Option<Uuid>,
    },
    #[serde(rename = "stagedAssetMetadata")]
    StagedAssetMetadata {
        #[serde(rename = "observationID")]
        observation_id: Uuid,
        status: String,
        assets: Vec<StagedAsset>,
        ordered_set_hash: String,
    },
}

impl ObservationResult {
    const fn id(&self) -> Uuid {
        match self {
            Self::CandidateOccupancy { observation_id, .. }
            | Self::FrozenTemplate { observation_id, .. }
            | Self::ExistingNote { observation_id, .. }
            | Self::StagedAssetMetadata { observation_id, .. } => *observation_id,
        }
    }

    const fn stream(&self) -> Option<(Uuid, u64)> {
        match self {
            Self::FrozenTemplate {
                byte_stream_id: Some(id),
                length,
                ..
            }
            | Self::ExistingNote {
                byte_stream_id: Some(id),
                length,
                ..
            } => Some((*id, *length)),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct StagedAsset {
    #[serde(rename = "sourceID")]
    pub source_id: Uuid,
    pub media_type: String,
    pub length: u64,
    pub sha256: String,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct MaterializationInput {
    pub contract_version: u32,
    #[serde(rename = "requestID")]
    pub request_id: Uuid,
    pub capture_source: String,
    pub created_at_epoch_milliseconds: i64,
    pub timezone: String,
    pub calendar: String,
    pub locale: String,
    pub operation: String,
    pub pins: Pins,
    pub payloads: Vec<Payload>,
    pub preset: Preset,
    pub preparation_revision: u64,
    pub snapshot_hash: String,
    pub control_byte_count: u64,
    pub observations: Vec<ObservationResult>,
    pub session: SessionPolicy,
    pub invocation: Invocation,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ObservationRequest {
    pub kind: &'static str,
    pub id: Uuid,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub logical_candidates: Option<Vec<Vec<String>>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub logical_path: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub required: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub maximum_bytes: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub template_capability_reference: Option<String>,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RequiredObservations {
    pub contract_version: u32,
    #[serde(rename = "requestID")]
    pub request_id: Uuid,
    pub preparation_revision: u64,
    pub snapshot_hash: String,
    pub observations: Vec<ObservationRequest>,
    pub aggregate_maximum_bytes: u64,
    pub ordering: &'static str,
}

pub fn prepare(bytes: &[u8]) -> Result<RequiredObservations, CoreError> {
    let input: PreparationInput = parse_control(bytes)?;
    validate_preparation(&input)?;
    let candidates = path_candidates(&input)?;
    let mut observations = Vec::new();
    if input.operation == "newNote" {
        observations.push(ObservationRequest {
            kind: "candidateOccupancy",
            id: derived_uuid(
                "vox.observation.v1",
                &json!({"kind":"candidateOccupancy","requestID":input.request_id}),
            )?,
            logical_candidates: Some(candidates.clone()),
            logical_path: None,
            required: None,
            maximum_bytes: None,
            template_capability_reference: None,
        });
    } else {
        let path = candidates.first().cloned().ok_or(CoreError::InvalidPath)?;
        observations.push(ObservationRequest {
            kind: "existingNote",
            id: derived_uuid(
                "vox.observation.v1",
                &json!({"kind":"existingNote","requestID":input.request_id}),
            )?,
            logical_candidates: None,
            logical_path: Some(path),
            required: Some(input.operation != "rollingNote"),
            maximum_bytes: Some(MAX_AGGREGATE_BYTES),
            template_capability_reference: None,
        });
    }
    if input.preset.metadata_policy.template_policy == "frozenObservation" {
        observations.push(ObservationRequest {
            kind: "frozenTemplate",
            id: derived_uuid(
                "vox.observation.v1",
                &json!({"kind":"frozenTemplate","requestID":input.request_id}),
            )?,
            logical_candidates: None,
            logical_path: None,
            required: Some(false),
            maximum_bytes: Some(MAX_AGGREGATE_BYTES),
            template_capability_reference: Some("native-frozen-template-v1".to_owned()),
        });
    }
    let snapshot_hash = sha256_hex(&canonical_bytes(&input)?);
    Ok(RequiredObservations {
        contract_version: REQUIRED_OBSERVATIONS_VERSION,
        request_id: input.request_id,
        preparation_revision: 1,
        snapshot_hash,
        observations,
        aggregate_maximum_bytes: MAX_AGGREGATE_BYTES,
        ordering: "listed",
    })
}

#[allow(clippy::too_many_lines)]
fn validate_preparation(input: &PreparationInput) -> Result<(), CoreError> {
    if input.contract_version != PREPARATION_INPUT_VERSION {
        return Err(CoreError::UnsupportedPreparationInput);
    }
    if !matches!(
        input.capture_source.as_str(),
        "app" | "share" | "keyboard" | "widget" | "shortcut" | "watch" | "wear"
    ) {
        return Err(CoreError::InvalidEnum);
    }
    if !(0..=4_102_444_800_000).contains(&input.created_at_epoch_milliseconds) {
        return Err(CoreError::IntegerOutOfRange);
    }
    bounded_string(&input.timezone, 1, 64)?;
    input
        .timezone
        .parse::<Tz>()
        .map_err(|_| CoreError::InvalidControl)?;
    if input.calendar != "gregorian" {
        return Err(CoreError::InvalidEnum);
    }
    bounded_string(&input.locale, 2, 35)?;
    if !matches!(
        input.operation.as_str(),
        "newNote"
            | "rollingNote"
            | "existingNoteAppend"
            | "existingNotePrepend"
            | "existingNoteHeading"
    ) {
        return Err(CoreError::InvalidEnum);
    }
    validate_pins(&input.pins)?;
    bounded_array(input.payloads.len(), 1, 128)?;
    for payload in &input.payloads {
        match payload {
            Payload::Text { text, .. } => bounded_string(text, 0, 65_536)?,
            Payload::Link { url, label, .. } => {
                bounded_string(url, 1, 8_192)?;
                bounded_string(label, 0, 4_096)?;
                if !(url.starts_with("http://") || url.starts_with("https://")) {
                    return Err(CoreError::InvalidRendering);
                }
            }
            Payload::Asset {
                media_type,
                length,
                sha256,
                safe_extension,
                original_name_policy,
                ..
            } => {
                bounded_string(media_type, 1, 127)?;
                if *length > 1_073_741_824 {
                    return Err(CoreError::IntegerOutOfRange);
                }
                validate_hash(sha256)?;
                bounded_string(safe_extension, 0, 16)?;
                if !safe_extension
                    .bytes()
                    .all(|byte| byte.is_ascii_lowercase() || byte.is_ascii_digit())
                {
                    return Err(CoreError::InvalidControl);
                }
                if !matches!(original_name_policy.as_str(), "discard" | "safeStem") {
                    return Err(CoreError::InvalidEnum);
                }
            }
        }
    }
    if input.preset.revision > i64::MAX as u64 || input.invocation.sequence > i64::MAX as u64 {
        return Err(CoreError::IntegerOutOfRange);
    }
    validate_hash(&input.preset.snapshot_hash)?;
    if input.preset.template_freeze_point != "firstPreparation" {
        return Err(CoreError::InvalidEnum);
    }
    if !matches!(
        input.preset.retry_marker_policy.as_str(),
        "none" | "voxCaptureCommentV1"
    ) {
        return Err(CoreError::InvalidEnum);
    }
    let route = &input.preset.route_policy;
    bounded_string(&route.note_name_template, 1, 1_024)?;
    validate_segments(&route.logical_folder)?;
    // One final note-name segment is added by the planner; artifact paths are capped at 32.
    if route.logical_folder.len() == 32 {
        return Err(CoreError::InvalidPath);
    }
    validate_segments(&route.attachment_folder)?;
    if let Some(prefix) = &route.entry_prefix {
        bounded_string(prefix, 0, 16_384)?;
    }
    if let Some(suffix) = &route.entry_suffix {
        bounded_string(suffix, 0, 16_384)?;
    }
    if route.extension_policy != "markdownDotMd" {
        return Err(CoreError::InvalidEnum);
    }
    if !matches!(
        route.collision_policy.as_str(),
        "fail" | "reuseIfHashMatches" | "deterministicSuffix"
    ) {
        return Err(CoreError::InvalidEnum);
    }
    if (input.operation == "newNote" && route.collision_policy != "deterministicSuffix")
        || (input.operation != "newNote"
            && !matches!(
                route.collision_policy.as_str(),
                "fail" | "reuseIfHashMatches"
            ))
    {
        return Err(CoreError::UnsupportedCollisionSemantics);
    }
    if let Some(period) = &route.rolling_period {
        if !matches!(
            period.as_str(),
            "daily" | "weekly" | "monthly" | "quarterly" | "yearly"
        ) {
            return Err(CoreError::InvalidEnum);
        }
    }
    if input.operation == "rollingNote" && route.rolling_period.is_none() {
        return Err(CoreError::InvalidControl);
    }
    if input.operation != "rollingNote" && route.rolling_period.is_some() {
        return Err(CoreError::InvalidControl);
    }
    if let Some(placement) = &route.placement {
        if !matches!(placement.as_str(), "append" | "prepend" | "beneathHeading") {
            return Err(CoreError::InvalidEnum);
        }
    }
    if route
        .heading_position
        .as_deref()
        .is_some_and(|p| !matches!(p, "top" | "bottom"))
    {
        return Err(CoreError::InvalidEnum);
    }
    let expected_placement = match input.operation.as_str() {
        "existingNoteAppend" => Some("append"),
        "existingNotePrepend" => Some("prepend"),
        "existingNoteHeading" => Some("beneathHeading"),
        "rollingNote" => route.placement.as_deref().or(Some("append")),
        _ => None,
    };
    if input.operation != "newNote"
        && route.placement.as_deref().unwrap_or("append") != expected_placement.unwrap_or("append")
    {
        return Err(CoreError::InvalidControl);
    }
    if expected_placement == Some("beneathHeading") {
        bounded_string(route.heading_title.as_deref().unwrap_or_default(), 1, 256)?;
        if !matches!(route.heading_level, Some(1..=6)) {
            return Err(CoreError::IntegerOutOfRange);
        }
        if !matches!(
            route.missing_heading_behavior.as_deref(),
            Some("fail" | "create")
        ) {
            return Err(CoreError::InvalidEnum);
        }
    } else if route.heading_title.is_some()
        || route.heading_level.is_some()
        || route.missing_heading_behavior.is_some()
        || route.heading_position.is_some()
    {
        return Err(CoreError::InvalidControl);
    }
    let metadata = &input.preset.metadata_policy;
    if !matches!(
        metadata.frontmatter_mode.as_str(),
        "none" | "merge" | "replace"
    ) || !matches!(
        metadata.template_policy.as_str(),
        "none" | "frozenObservation"
    ) || !matches!(metadata.line_ending.as_str(), "lf" | "preserveExisting")
    {
        return Err(CoreError::InvalidEnum);
    }
    if metadata.frontmatter_mode == "replace" || metadata.line_ending != "lf" {
        return Err(CoreError::UnsupportedOperation);
    }
    if !matches!(
        metadata.scope.as_deref().unwrap_or("document"),
        "document" | "entry"
    ) {
        return Err(CoreError::InvalidEnum);
    }
    if let Some(property) = &metadata.transcript_property {
        bounded_string(&property.name, 1, 128)?;
        bounded_string(&property.value, 0, 65_536)?;
        if !property
            .name
            .chars()
            .all(|c| c.is_alphanumeric() || matches!(c, '_' | '-'))
        {
            return Err(CoreError::InvalidRendering);
        }
    }
    bounded_array(metadata.ordered_fields.len(), 0, 128)?;
    let mut field_names = BTreeSet::new();
    for field in &metadata.ordered_fields {
        bounded_string(&field.name, 1, 128)?;
        bounded_string(&field.value, 0, 8_192)?;
        if field.name.contains(['\n', '\r']) || !field_names.insert(field.name.as_str()) {
            return Err(CoreError::InvalidRendering);
        }
    }
    let destination = &input.preset.destination_policy;
    bounded_string(&destination.capability_reference, 1, 128)?;
    if !matches!(
        destination.capability_class.as_str(),
        "userVault" | "recordingExport"
    ) || !matches!(
        destination.expected_case_sensitivity.as_str(),
        "unknown" | "sensitive" | "insensitive"
    ) {
        return Err(CoreError::InvalidEnum);
    }
    if destination.capability_class != "userVault" {
        return Err(CoreError::UnsupportedOperation);
    }
    if destination.expected_case_sensitivity != "sensitive" {
        return Err(CoreError::UnsupportedCollisionSemantics);
    }
    if !matches!(
        input.invocation.location_outcome.as_str(),
        "notRequested" | "unavailable" | "coordinatesFrozen" | "labelFrozen"
    ) {
        return Err(CoreError::InvalidEnum);
    }
    let snapshot = input.invocation.location_snapshot.as_ref();
    match input.invocation.location_outcome.as_str() {
        "coordinatesFrozen" | "labelFrozen" if snapshot.is_none() => {
            return Err(CoreError::InvalidControl);
        }
        "notRequested" | "unavailable" if snapshot.is_some() => {
            return Err(CoreError::InvalidControl);
        }
        _ => {}
    }
    if input.invocation.location_outcome == "unavailable" {
        if !matches!(
            input.invocation.location_attempted_at_epoch_milliseconds,
            Some(0..=4_102_444_800_000)
        ) {
            return Err(CoreError::IntegerOutOfRange);
        }
    } else if input
        .invocation
        .location_attempted_at_epoch_milliseconds
        .is_some()
    {
        return Err(CoreError::InvalidControl);
    }
    if let Some(reason) = input.invocation.location_unavailable_reason.as_deref() {
        if input.invocation.location_outcome != "unavailable" {
            return Err(CoreError::InvalidControl);
        }
        if !matches!(
            reason,
            "permissionDenied"
                | "restricted"
                | "notDetermined"
                | "reducedAccuracy"
                | "timeout"
                | "cancelled"
                | "unavailable"
        ) {
            return Err(CoreError::InvalidEnum);
        }
    }
    if let Some(snapshot) = snapshot {
        if !(-90_000_000..=90_000_000).contains(&snapshot.latitude_e6)
            || !(-180_000_000..=180_000_000).contains(&snapshot.longitude_e6)
            || !(0..=4_102_444_800_000).contains(&snapshot.captured_at_epoch_milliseconds)
            || snapshot
                .accuracy_millimeters
                .is_some_and(|value| value > 100_000_000)
        {
            return Err(CoreError::IntegerOutOfRange);
        }
        if !matches!(snapshot.precision.as_str(), "exact" | "city")
            || !matches!(
                snapshot.source.as_str(),
                "app" | "share" | "keyboard" | "widget" | "shortcut" | "watch" | "wear"
            )
        {
            return Err(CoreError::InvalidEnum);
        }
        if let Some(label) = &snapshot.label {
            let values = [
                label.place.as_deref(),
                label.city.as_deref(),
                label.region.as_deref(),
                label.country.as_deref(),
            ];
            if values.iter().all(Option::is_none)
                || values
                    .iter()
                    .flatten()
                    .any(|value| value.is_empty() || value.len() > 512 || value.trim() != *value)
                || (snapshot.precision == "city" && label.place.is_some())
            {
                return Err(CoreError::InvalidControl);
            }
        }
    }
    if (input.invocation.location_outcome == "labelFrozen")
        != snapshot.and_then(|value| value.label.as_ref()).is_some()
    {
        return Err(CoreError::InvalidControl);
    }
    if let Some(observation) = &input.invocation.location_label_observation {
        if !matches!(
            observation.lookup_class.as_str(),
            "none" | "offline" | "systemMayUseNetwork"
        ) || !matches!(
            observation.outcome.as_str(),
            "notRequested" | "unavailable" | "frozen"
        ) {
            return Err(CoreError::InvalidEnum);
        }
        if (!observation.requested
            && (observation.lookup_class != "none"
                || observation.consent_version.is_some()
                || observation.outcome != "notRequested"))
            || (observation.requested
                && (observation.lookup_class == "none" || observation.outcome == "notRequested"))
            || ((observation.lookup_class == "systemMayUseNetwork")
                != observation.consent_version.is_some())
            || ((observation.outcome == "frozen")
                != (input.invocation.location_outcome == "labelFrozen"))
        {
            return Err(CoreError::InvalidControl);
        }
    }
    if let Some(policy) = &input.preset.location_policy {
        if !matches!(policy.precision.as_str(), "exact" | "city")
            || !matches!(
                policy.output_mode.as_str(),
                "structured" | "advancedTemplate"
            )
        {
            return Err(CoreError::InvalidEnum);
        }
        bounded_string(&policy.collection_key, 1, 128)?;
        if !valid_yaml_key(&policy.collection_key) {
            return Err(CoreError::InvalidRendering);
        }
        bounded_string(&policy.advanced_template, 0, 8_192)?;
        if !matches!(
            policy.label_lookup_class.as_str(),
            "none" | "offline" | "systemMayUseNetwork"
        ) {
            return Err(CoreError::InvalidEnum);
        }
        if (policy.label_lookup_class == "systemMayUseNetwork")
            != policy.label_consent_version.is_some()
        {
            return Err(CoreError::InvalidControl);
        }
        bounded_array(policy.structured_fields.len(), 0, 15)?;
        let mut location_fields = BTreeSet::new();
        let mut location_output_keys = BTreeSet::new();
        for selection in &policy.structured_fields {
            if !matches!(
                selection.field.as_str(),
                "coordinates"
                    | "latitude"
                    | "longitude"
                    | "place"
                    | "city"
                    | "region"
                    | "country"
                    | "appleMapsURL"
                    | "googleMapsURL"
                    | "openStreetMapURL"
                    | "geoURI"
                    | "accuracy"
                    | "timestamp"
                    | "source"
                    | "id"
            ) {
                return Err(CoreError::InvalidEnum);
            }
            bounded_string(&selection.output_key, 1, 64)?;
            if !valid_yaml_key(&selection.output_key)
                || !location_fields.insert(selection.field.as_str())
                || !location_output_keys.insert(selection.output_key.as_str())
                || ((selection.field == "id") != (selection.output_key == "id"))
            {
                return Err(CoreError::InvalidRendering);
            }
        }
        if policy.output_mode == "advancedTemplate"
            && policy.metadata_output_enabled
            && policy.advanced_template.trim().is_empty()
        {
            return Err(CoreError::InvalidRendering);
        }
        if policy.is_enabled && snapshot.is_some_and(|value| value.precision != policy.precision) {
            return Err(CoreError::InvalidControl);
        }
        if let Some(observation) = &input.invocation.location_label_observation {
            if observation.requested
                && (observation.lookup_class != policy.label_lookup_class
                    || observation.consent_version != policy.label_consent_version)
            {
                return Err(CoreError::InvalidControl);
            }
        }
    } else if snapshot.is_some()
        || input
            .invocation
            .location_label_observation
            .as_ref()
            .is_some_and(|observation| observation.requested)
    {
        return Err(CoreError::InvalidControl);
    }
    Ok(())
}

fn valid_yaml_key(value: &str) -> bool {
    value.bytes().enumerate().all(|(index, byte)| {
        if index == 0 {
            byte.is_ascii_alphabetic() || byte == b'_'
        } else {
            byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'-')
        }
    })
}

fn validate_pins(pins: &Pins) -> Result<(), CoreError> {
    bounded_string(&pins.core_version, 1, 64)?;
    bounded_string(&pins.renderer_revision, 1, 64)?;
    bounded_string(&pins.profile_id, 1, 64)?;
    if pins.profile_version == 0 || pins.profile_version > i32::MAX as u32 {
        return Err(CoreError::IntegerOutOfRange);
    }
    if let Some(value) = &pins.model_profile_id {
        bounded_string(value, 1, 64)?;
    }
    if let Some(value) = &pins.model_revision {
        bounded_string(value, 1, 64)?;
    }
    if pins.core_version != CORE_VERSION {
        return Err(CoreError::UnsupportedCoreApi);
    }
    if pins.renderer_revision != RENDERER_REVISION {
        return Err(CoreError::UnsupportedRenderer);
    }
    if pins.profile_id != PROFILE_ID || pins.profile_version != PROFILE_VERSION {
        return Err(CoreError::UnsupportedProfile);
    }
    if pins.model_profile_id.is_some() || pins.model_revision.is_some() {
        return Err(CoreError::UnsupportedModel);
    }
    Ok(())
}

fn bounded_string(value: &str, minimum: usize, maximum: usize) -> Result<(), CoreError> {
    let length = value.chars().count();
    if length > maximum {
        Err(CoreError::StringTooLarge)
    } else if length < minimum {
        Err(CoreError::InvalidControl)
    } else {
        Ok(())
    }
}

fn bounded_array(length: usize, minimum: usize, maximum: usize) -> Result<(), CoreError> {
    if length > maximum {
        Err(CoreError::ArrayTooLarge)
    } else if length < minimum {
        Err(CoreError::InvalidControl)
    } else {
        Ok(())
    }
}

fn validate_hash(value: &str) -> Result<(), CoreError> {
    if value.len() == 64
        && value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || matches!(byte, b'a'..=b'f'))
    {
        Ok(())
    } else {
        Err(CoreError::InvalidHash)
    }
}

pub fn path_candidates(input: &PreparationInput) -> Result<Vec<Vec<String>>, CoreError> {
    let rendered = render_path_tokens(
        &input.preset.route_policy.note_name_template,
        input.created_at_epoch_milliseconds,
        &input.timezone,
        input.request_id,
        &input.capture_source,
        input.preset.route_policy.rolling_period.as_deref(),
    )?;
    let trimmed = rendered.trim_matches(char::is_whitespace);
    let name = if suffix_extension(trimmed).is_some() {
        trimmed.to_owned()
    } else {
        format!("{trimmed}.md")
    };
    validate_segment(&name)?;
    let candidate_count: u16 = if input.operation == "newNote" { 256 } else { 1 };
    let mut result = Vec::with_capacity(usize::from(candidate_count));
    for suffix in 1..=candidate_count {
        let mut path = input.preset.route_policy.logical_folder.clone();
        let candidate = if suffix == 1 {
            name.clone()
        } else {
            suffixed(&name, suffix)
        };
        path.push(candidate);
        result.push(path);
    }
    Ok(result)
}

fn render_path_tokens(
    template: &str,
    epoch_ms: i64,
    timezone: &str,
    request_id: Uuid,
    source: &str,
    rolling_period: Option<&str>,
) -> Result<String, CoreError> {
    let mut rendered = render_tokens(template, epoch_ms, timezone, request_id, source)?;
    let timezone: Tz = timezone.parse().map_err(|_| CoreError::InvalidControl)?;
    let date = timezone
        .timestamp_millis_opt(epoch_ms)
        .single()
        .ok_or(CoreError::InvalidControl)?;
    let iso = date.iso_week();
    let period = match rolling_period {
        Some("daily") | None => format!("{:04}-{:02}-{:02}", date.year(), date.month(), date.day()),
        Some("weekly") => format!("{:04}-W{:02}", iso.year(), iso.week()),
        Some("monthly") => format!("{:04}-{:02}", date.year(), date.month()),
        Some("quarterly") => format!("{:04}-Q{}", date.year(), (date.month() - 1) / 3 + 1),
        Some("yearly") => format!("{:04}", date.year()),
        Some(_) => return Err(CoreError::InvalidEnum),
    };
    rendered = rendered.replace("{period}", &period);
    Ok(rendered)
}

fn suffixed(name: &str, suffix: u16) -> String {
    match suffix_extension(name) {
        Some((stem, extension)) => format!("{stem}-{suffix}.{extension}"),
        None => format!("{name}-{suffix}"),
    }
}

fn suffix_extension(name: &str) -> Option<(&str, &str)> {
    let index = name.rfind('.')?;
    (index > 0 && index + 1 < name.len()).then(|| (&name[..index], &name[index + 1..]))
}

pub fn render_tokens(
    template: &str,
    epoch_ms: i64,
    timezone: &str,
    request_id: Uuid,
    source: &str,
) -> Result<String, CoreError> {
    render_tokens_with_location(template, epoch_ms, timezone, request_id, source, "")
}

fn render_tokens_for_input(
    template: &str,
    input: &MaterializationInput,
) -> Result<String, CoreError> {
    let location = location_map_link(input)?.unwrap_or_default();
    render_tokens_with_location(
        template,
        input.created_at_epoch_milliseconds,
        &input.timezone,
        input.request_id,
        &input.capture_source,
        &location,
    )
}

fn render_tokens_with_location(
    template: &str,
    epoch_ms: i64,
    timezone: &str,
    request_id: Uuid,
    source: &str,
    location: &str,
) -> Result<String, CoreError> {
    let timezone: Tz = timezone.parse().map_err(|_| CoreError::InvalidControl)?;
    let date = timezone
        .timestamp_millis_opt(epoch_ms)
        .single()
        .ok_or(CoreError::InvalidControl)?;
    let iso = date.iso_week();
    let year = format!("{:04}", date.year());
    let month = format!("{:02}", date.month());
    let day = format!("{:02}", date.day());
    let hour = format!("{:02}", date.hour());
    let minute = format!("{:02}", date.minute());
    let second = format!("{:02}", date.second());
    let week = format!("{:04}-W{:02}", iso.year(), iso.week());
    let id = request_id.hyphenated().to_string();
    let replacements = [
        (
            "{timestamp}",
            format!("{year}-{month}-{day}-{hour}{minute}{second}"),
        ),
        ("{date}", format!("{year}-{month}-{day}")),
        ("{time}", format!("{hour}{minute}{second}")),
        ("{year}", year.clone()),
        ("{YR}", year[year.len() - 2..].to_owned()),
        ("{month}", month),
        ("{day}", day),
        ("{week}", week),
        ("{hour}", hour),
        ("{minute}", minute),
        ("{second}", second),
        ("{source}", source.to_owned()),
        ("{id}", id.clone()),
        ("{id8}", id[..8].to_owned()),
        ("{location}", location.to_owned()),
    ];
    Ok(replacements
        .into_iter()
        .fold(template.to_owned(), |value, (token, replacement)| {
            value.replace(token, &replacement)
        }))
}

fn location_map_link(input: &MaterializationInput) -> Result<Option<String>, CoreError> {
    let Some(policy) = input.preset.location_policy.as_ref() else {
        return Ok(None);
    };
    if !policy.is_enabled {
        return Ok(None);
    }
    let Some(snapshot) = input.invocation.location_snapshot.as_ref() else {
        return Ok(None);
    };
    let formatted = formatted_location(snapshot, policy)?;
    Ok(Some(format!("[Location]({})", formatted.google_maps_url)))
}

struct FormattedLocation {
    latitude: String,
    longitude: String,
    coordinates: String,
    apple_maps_url: String,
    google_maps_url: String,
    open_street_map_url: String,
    geo_uri: String,
    accuracy: Option<String>,
    timestamp: String,
}

fn formatted_location(
    snapshot: &LocationSnapshot,
    policy: &LocationPolicy,
) -> Result<FormattedLocation, CoreError> {
    let city = policy.precision == "city" || snapshot.precision == "city";
    let decimals = if city { 2 } else { 6 };
    let latitude = format_coordinate(snapshot.latitude_e6, decimals);
    let longitude = format_coordinate(snapshot.longitude_e6, decimals);
    let coordinates = format!("{latitude}, {longitude}");
    let query = format!("{latitude}%2C{longitude}");
    let map_label = snapshot
        .label
        .as_ref()
        .and_then(|label| {
            label
                .place
                .as_ref()
                .or(label.city.as_ref())
                .or(label.region.as_ref())
                .or(label.country.as_ref())
        })
        .map_or_else(
            || format!("{latitude}%2C%20{longitude}"),
            |value| percent_encode_query(value),
        );
    let zoom = if city { 10 } else { 16 };
    let accuracy_meters = snapshot
        .accuracy_millimeters
        .map(u32::try_from)
        .transpose()
        .map_err(|_| CoreError::IntegerOutOfRange)?
        .map(|millimeters| f64::from(millimeters) / 1_000.0);
    let accuracy = accuracy_meters.map(|meters| format!("{meters:.1} m"));
    let geo_accuracy = accuracy_meters
        .map(|meters| format!(";u={meters:.1}"))
        .unwrap_or_default();
    let timestamp = chrono::Utc
        .timestamp_millis_opt(snapshot.captured_at_epoch_milliseconds)
        .single()
        .ok_or(CoreError::InvalidControl)?
        .format("%Y-%m-%dT%H:%M:%S%.3fZ")
        .to_string();
    Ok(FormattedLocation {
        latitude: latitude.clone(),
        longitude: longitude.clone(),
        coordinates,
        apple_maps_url: format!("https://maps.apple.com/?ll={query}&q={map_label}"),
        google_maps_url: format!("https://www.google.com/maps/search/?api=1&query={query}"),
        open_street_map_url: format!(
            "https://www.openstreetmap.org/?mlat={latitude}&mlon={longitude}#map={zoom}/{latitude}/{longitude}"
        ),
        geo_uri: format!("geo:{latitude},{longitude}{geo_accuracy}"),
        accuracy,
        timestamp,
    })
}

fn percent_encode_query(value: &str) -> String {
    let mut encoded = String::with_capacity(value.len());
    for byte in value.as_bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_' | b'~') {
            encoded.push(char::from(*byte));
        } else {
            use std::fmt::Write as _;
            let _ = write!(encoded, "%{byte:02X}");
        }
    }
    encoded
}

fn format_coordinate(value_e6: i64, decimals: u32) -> String {
    let divisor = 10_i64.pow(6 - decimals);
    let scaled = value_e6 / divisor;
    let fraction_base = 10_u64.pow(decimals);
    let absolute = scaled.unsigned_abs();
    let sign = if scaled < 0 { "-" } else { "" };
    format!(
        "{sign}{}.{:0width$}",
        absolute / fraction_base,
        absolute % fraction_base,
        width = decimals as usize,
    )
}

struct RenderedLocationMetadata {
    document_lines: Vec<String>,
    inline_lines: Vec<String>,
}

fn render_location_metadata(
    input: &MaterializationInput,
    metadata_scope: &str,
) -> Result<Option<RenderedLocationMetadata>, CoreError> {
    let Some(policy) = input.preset.location_policy.as_ref() else {
        return Ok(None);
    };
    if !policy.is_enabled || !policy.metadata_output_enabled {
        return Ok(None);
    }
    let Some(snapshot) = input.invocation.location_snapshot.as_ref() else {
        return Ok(None);
    };
    if policy.output_mode == "advancedTemplate" && metadata_scope == "entry" {
        return Err(CoreError::InvalidRendering);
    }
    let formatted = formatted_location(snapshot, policy)?;
    let request_id = input.request_id.hyphenated().to_string();
    let mut values = BTreeMap::new();
    values.insert("coordinates", formatted.coordinates.clone());
    values.insert("latitude", formatted.latitude.clone());
    values.insert("longitude", formatted.longitude.clone());
    values.insert("appleMapsURL", formatted.apple_maps_url.clone());
    values.insert("googleMapsURL", formatted.google_maps_url.clone());
    values.insert("openStreetMapURL", formatted.open_street_map_url.clone());
    values.insert("geoURI", formatted.geo_uri.clone());
    values.insert("timestamp", formatted.timestamp.clone());
    values.insert("source", snapshot.source.clone());
    values.insert("id", request_id.clone());
    if let Some(label) = &snapshot.label {
        if let Some(value) = &label.place {
            values.insert("place", value.clone());
        }
        if let Some(value) = &label.city {
            values.insert("city", value.clone());
        }
        if let Some(value) = &label.region {
            values.insert("region", value.clone());
        }
        if let Some(value) = &label.country {
            values.insert("country", value.clone());
        }
    }
    if let Some(accuracy) = formatted.accuracy.clone() {
        values.insert("accuracy", accuracy);
    }

    if metadata_scope == "entry" {
        let mut inline_lines = vec![format!("location.id:: {request_id}")];
        for selection in &policy.structured_fields {
            if selection.field == "id" {
                continue;
            }
            if let Some(value) = structured_location_value(&selection.field, &formatted, &values) {
                inline_lines.push(format!("location.{}:: {value}", selection.output_key));
            }
        }
        return Ok(Some(RenderedLocationMetadata {
            document_lines: Vec::new(),
            inline_lines,
        }));
    }

    let item_lines = if policy.output_mode == "structured" {
        let mut lines = vec![format!("id: {}", yaml_scalar(&request_id))];
        for selection in &policy.structured_fields {
            if selection.field == "id" {
                continue;
            }
            if let Some(value) = structured_location_value(&selection.field, &formatted, &values) {
                lines.push(format!("{}: {value}", selection.output_key));
            }
        }
        lines
    } else {
        let mut lines = vec![format!("id: {}", yaml_scalar(&request_id))];
        lines.extend(render_advanced_location_template(
            &policy.advanced_template,
            &values,
        )?);
        lines
    };
    let mut document_lines = vec![format!("{}:", policy.collection_key)];
    for (index, line) in item_lines.into_iter().enumerate() {
        if index == 0 {
            document_lines.push(format!("  - {line}"));
        } else {
            document_lines.push(format!("    {line}"));
        }
    }
    let output_bytes = document_lines.iter().map(String::len).sum::<usize>();
    if output_bytes > 16_384 {
        return Err(CoreError::StringTooLarge);
    }
    Ok(Some(RenderedLocationMetadata {
        document_lines,
        inline_lines: Vec::new(),
    }))
}

fn structured_location_value(
    field: &str,
    formatted: &FormattedLocation,
    values: &BTreeMap<&str, String>,
) -> Option<String> {
    match field {
        "coordinates" => Some(format!("[{}, {}]", formatted.latitude, formatted.longitude)),
        "latitude" => Some(formatted.latitude.clone()),
        "longitude" => Some(formatted.longitude.clone()),
        "accuracy" => formatted
            .accuracy
            .as_deref()
            .and_then(|value| value.split(' ').next())
            .map(str::to_owned),
        _ => values.get(field).map(|value| yaml_scalar(value)),
    }
}

fn render_advanced_location_template(
    template: &str,
    values: &BTreeMap<&str, String>,
) -> Result<Vec<String>, CoreError> {
    let normalized = normalize_newlines(template);
    let lines = normalized.lines().collect::<Vec<_>>();
    if normalized.len() > 8_192 || lines.len() > 128 {
        return Err(CoreError::StringTooLarge);
    }
    let mut output = Vec::new();
    for line in lines {
        if line.contains('\t') || matches!(line.trim(), "---" | "...") {
            return Err(CoreError::InvalidRendering);
        }
        let mut rendered = line.to_owned();
        while let Some(start) = rendered.find("{{") {
            let tail = &rendered[start + 2..];
            let Some(end) = tail.find("}}") else {
                return Err(CoreError::InvalidRendering);
            };
            let token = tail[..end].trim();
            let value = values.get(token).ok_or(CoreError::InvalidRendering)?;
            rendered.replace_range(start..start + 2 + end + 2, value);
        }
        if !rendered.trim().is_empty() {
            if !rendered.contains(':') {
                return Err(CoreError::InvalidRendering);
            }
            output.push(rendered);
        }
    }
    if output.is_empty() {
        return Err(CoreError::InvalidRendering);
    }
    Ok(output)
}

fn validate_segments(segments: &[String]) -> Result<(), CoreError> {
    bounded_array(segments.len(), 0, 32)?;
    segments
        .iter()
        .try_for_each(|segment| validate_segment(segment))
}

fn validate_segment(segment: &str) -> Result<(), CoreError> {
    bounded_string(segment, 1, 255)?;
    if matches!(segment, "." | "..") || segment.contains(['/', '\\', '\0']) {
        return Err(CoreError::InvalidPath);
    }
    Ok(())
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ArtifactDescriptor {
    #[serde(rename = "artifactID")]
    pub artifact_id: Uuid,
    #[serde(rename = "operationID")]
    pub operation_id: Uuid,
    #[serde(rename = "streamID")]
    pub stream_id: Uuid,
    pub commit_sequence: u32,
    pub kind: &'static str,
    pub media_type: &'static str,
    pub length: u64,
    #[serde(rename = "resultSHA256")]
    pub result_sha256: String,
    pub receipt_kind: &'static str,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ArtifactDescriptors {
    pub kind: &'static str,
    #[serde(rename = "requestID")]
    pub request_id: Uuid,
    pub artifacts: Vec<ArtifactDescriptor>,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PreparedChunk {
    pub kind: &'static str,
    #[serde(rename = "artifactID")]
    pub artifact_id: Uuid,
    #[serde(rename = "streamID")]
    pub stream_id: Uuid,
    pub sequence: u32,
    pub bytes: Vec<u8>,
    pub byte_count: u64,
    pub chunk_sha256: String,
    pub eof: bool,
}

#[derive(Clone, Debug, Eq, PartialEq, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct DrainedHashes {
    pub kind: String,
    #[serde(rename = "requestID")]
    pub request_id: Uuid,
    pub artifacts: Vec<DrainedArtifactHash>,
}

#[derive(Clone, Debug, Eq, PartialEq, Deserialize, Serialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct DrainedArtifactHash {
    #[serde(rename = "artifactID")]
    pub artifact_id: Uuid,
    #[serde(rename = "streamID")]
    pub stream_id: Uuid,
    pub length: u64,
    #[serde(rename = "resultSHA256")]
    pub result_sha256: String,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum State {
    Input,
    Sealed,
    Draining,
    Drained,
    Finalized,
    Cancelled,
    Failed,
}

#[derive(Clone, Debug)]
enum BufferedObservation {
    Uniform { byte: Option<u8>, length: usize },
    Bytes(Vec<u8>),
}

impl BufferedObservation {
    fn append(&mut self, bytes: &[u8]) -> Result<(), CoreError> {
        if bytes.is_empty() {
            return Ok(());
        }
        match self {
            Self::Uniform { byte, length } => {
                let candidate = bytes[0];
                let remains_uniform = bytes.iter().all(|value| *value == candidate)
                    && byte.is_none_or(|value| value == candidate);
                let next_length = length
                    .checked_add(bytes.len())
                    .ok_or(CoreError::AggregateTooLarge)?;
                if remains_uniform {
                    *byte = Some(candidate);
                    *length = next_length;
                    return Ok(());
                }
                let mut expanded = Vec::new();
                expanded
                    .try_reserve_exact(next_length)
                    .map_err(|_| CoreError::AggregateTooLarge)?;
                if let Some(value) = byte {
                    expanded.resize(*length, *value);
                }
                expanded.extend_from_slice(bytes);
                *self = Self::Bytes(expanded);
                Ok(())
            }
            Self::Bytes(buffered) => {
                buffered
                    .try_reserve_exact(bytes.len())
                    .map_err(|_| CoreError::AggregateTooLarge)?;
                buffered.extend_from_slice(bytes);
                Ok(())
            }
        }
    }

    #[cfg(test)]
    fn retained_bytes(&self) -> usize {
        match self {
            Self::Uniform { .. } => 0,
            Self::Bytes(bytes) => bytes.len(),
        }
    }
}

#[derive(Clone, Debug)]
struct InputStream {
    id: Uuid,
    kind: &'static str,
    expected_length: u64,
    expected_sha256: String,
    length: u64,
    hasher: Sha256,
    template: Option<BufferedObservation>,
    next_sequence: u32,
    eof: bool,
}

#[derive(Clone, Debug)]
pub struct MaterializationSession {
    input: Option<MaterializationInput>,
    state: State,
    streams: Vec<InputStream>,
    next_stream: usize,
    aggregate: u64,
    output: Option<Vec<u8>>,
    descriptor: Option<ArtifactDescriptor>,
    drain_offset: usize,
    drain_sequence: u32,
}

impl MaterializationSession {
    pub fn new(control: &[u8]) -> Result<Self, CoreError> {
        let input: MaterializationInput = parse_control(control)?;
        validate_materialization(&input, control.len())?;
        validate_observations(&input.observations)?;
        let mut seen = BTreeSet::new();
        let mut streams = Vec::new();
        let mut declared_stream_bytes = 0_u64;
        for observation in &input.observations {
            if !seen.insert(observation.id()) {
                return Err(CoreError::ObservationMismatch);
            }
            match observation {
                ObservationResult::CandidateOccupancy {
                    status,
                    logical_paths,
                    ordered_set_hash,
                    ..
                } => {
                    if status != "present"
                        || sha256_hex(&canonical_bytes(logical_paths)?) != *ordered_set_hash
                    {
                        return Err(CoreError::ObservationMismatch);
                    }
                }
                ObservationResult::FrozenTemplate {
                    status,
                    length,
                    sha256,
                    byte_stream_id,
                    ..
                }
                | ObservationResult::ExistingNote {
                    status,
                    length,
                    sha256,
                    byte_stream_id,
                    ..
                } => {
                    let absent = status == "absent"
                        && *length == 0
                        && sha256 == ZERO_HASH
                        && byte_stream_id.is_none();
                    let present = status == "present" && byte_stream_id.is_some();
                    if !absent && !present {
                        return Err(CoreError::ObservationMismatch);
                    }
                }
                ObservationResult::StagedAssetMetadata { .. } => {
                    return Err(CoreError::UnsupportedOperation);
                }
            }
            if let Some((id, length)) = observation.stream() {
                declared_stream_bytes = declared_stream_bytes
                    .checked_add(length)
                    .ok_or(CoreError::AggregateTooLarge)?;
                if declared_stream_bytes > MAX_AGGREGATE_BYTES {
                    return Err(CoreError::AggregateTooLarge);
                }
                let sha256 = match observation {
                    ObservationResult::FrozenTemplate { sha256, .. }
                    | ObservationResult::ExistingNote { sha256, .. } => sha256.clone(),
                    _ => unreachable!(),
                };
                streams.push(InputStream {
                    id,
                    kind: match observation {
                        ObservationResult::FrozenTemplate { .. } => "frozenTemplate",
                        ObservationResult::ExistingNote { .. } => "existingNote",
                        _ => unreachable!(),
                    },
                    expected_length: length,
                    expected_sha256: sha256,
                    length: 0,
                    hasher: Sha256::new(),
                    template: Some(
                        if matches!(observation, ObservationResult::FrozenTemplate { .. }) {
                            BufferedObservation::Uniform {
                                byte: None,
                                length: 0,
                            }
                        } else {
                            BufferedObservation::Bytes(Vec::new())
                        },
                    ),
                    next_sequence: 0,
                    eof: false,
                });
            }
        }
        Ok(Self {
            input: Some(input),
            state: State::Input,
            streams,
            next_stream: 0,
            aggregate: 0,
            output: None,
            descriptor: None,
            drain_offset: 0,
            drain_sequence: 0,
        })
    }

    pub fn push_observation(
        &mut self,
        stream_id: Uuid,
        sequence: u32,
        bytes: &[u8],
        eof: bool,
    ) -> Result<(), CoreError> {
        self.ensure_state(State::Input)?;
        if bytes.len() > MAX_CHUNK_BYTES {
            return self.fail(CoreError::ChunkTooLarge);
        }
        let Some(stream) = self.streams.get_mut(self.next_stream) else {
            return self.fail(CoreError::ObservationSequence);
        };
        if stream.id != stream_id || stream.next_sequence != sequence || stream.eof {
            return self.fail(CoreError::ObservationSequence);
        }
        let Some(aggregate) = self.aggregate.checked_add(bytes.len() as u64) else {
            return self.fail(CoreError::AggregateTooLarge);
        };
        self.aggregate = aggregate;
        if self.aggregate > MAX_AGGREGATE_BYTES {
            return self.fail(CoreError::AggregateTooLarge);
        }
        let Some(length) = stream.length.checked_add(bytes.len() as u64) else {
            return self.fail(CoreError::AggregateTooLarge);
        };
        stream.length = length;
        if stream.length > stream.expected_length {
            return self.fail(CoreError::InvalidObservationStream);
        }
        stream.hasher.update(bytes);
        let buffering = stream
            .template
            .as_mut()
            .map_or(Ok(()), |template| template.append(bytes));
        let Some(next_sequence) = stream.next_sequence.checked_add(1) else {
            return self.fail(CoreError::ObservationSequence);
        };
        stream.next_sequence = next_sequence;
        if eof {
            stream.eof = true;
            if stream.length != stream.expected_length
                || hex_lower(&stream.hasher.clone().finalize()) != stream.expected_sha256
            {
                return self.fail(CoreError::InvalidObservationStream);
            }
            self.next_stream += 1;
        }
        if let Err(error) = buffering {
            return self.fail(error);
        }
        Ok(())
    }

    pub fn seal(&mut self) -> Result<ArtifactDescriptors, CoreError> {
        if self.state != State::Input {
            return self.terminal_error();
        }
        if self.next_stream != self.streams.len() {
            return self.fail(CoreError::Incomplete);
        }
        let (path, bytes, request_id) = {
            let Some(input) = self.input.as_ref() else {
                return self.fail(CoreError::Incomplete);
            };
            let template = self
                .streams
                .iter()
                .find(|stream| stream.kind == "frozenTemplate")
                .and_then(|stream| stream.template.as_ref());
            let existing_note = self
                .streams
                .iter()
                .find(|stream| stream.kind == "existingNote")
                .and_then(|stream| stream.template.as_ref());
            let (path, bytes) = match materialize_buffered(input, template, existing_note) {
                Ok(value) => value,
                Err(error) => return self.fail(error),
            };
            (path, bytes, input.request_id)
        };
        // Once materialization succeeds, streamed observations have been consumed.
        // Drop their hashers and any non-uniform captured template bytes before the
        // output drain begins instead of retaining both input and output buffers.
        self.streams = Vec::new();
        if bytes.len() as u64 > MAX_AGGREGATE_BYTES {
            return self.fail(CoreError::AggregateTooLarge);
        }
        let hash = sha256_hex(&bytes);
        let operation = self
            .input
            .as_ref()
            .map_or("newNote", |input| input.operation.as_str());
        let operation_id = match operation_id(request_id, 0, operation) {
            Ok(value) => value,
            Err(error) => return self.fail(error),
        };
        let artifact_id = match artifact_id(operation_id, "note", &path) {
            Ok(value) => value,
            Err(error) => return self.fail(error),
        };
        let stream_id = match stream_id(artifact_id, bytes.len() as u64, &hash) {
            Ok(value) => value,
            Err(error) => return self.fail(error),
        };
        let descriptor = ArtifactDescriptor {
            artifact_id,
            operation_id,
            stream_id,
            commit_sequence: 0,
            kind: "note",
            media_type: "text/markdown; charset=utf-8",
            length: bytes.len() as u64,
            result_sha256: hash,
            receipt_kind: "noteCommit",
        };
        self.output = Some(bytes);
        self.descriptor = Some(descriptor.clone());
        self.state = State::Sealed;
        Ok(ArtifactDescriptors {
            kind: "expectedArtifactDescriptors",
            request_id,
            artifacts: vec![descriptor],
        })
    }

    pub fn drain(
        &mut self,
        artifact_id: Uuid,
        sequence: u32,
        maximum_bytes: u64,
    ) -> Result<PreparedChunk, CoreError> {
        if !matches!(self.state, State::Sealed | State::Draining) {
            return self.terminal_error();
        }
        if maximum_bytes == 0 || maximum_bytes > MAX_CHUNK_BYTES as u64 {
            return self.fail(CoreError::ChunkTooLarge);
        }
        let (descriptor_artifact_id, descriptor_stream_id) = match self.descriptor.as_ref() {
            Some(descriptor) => (descriptor.artifact_id, descriptor.stream_id),
            None => return self.fail(CoreError::Incomplete),
        };
        if descriptor_artifact_id != artifact_id || sequence != self.drain_sequence {
            return self.fail(CoreError::DescriptorMismatch);
        }
        if sequence > MAX_PREPARED_CHUNK_SEQUENCE {
            return self.fail(CoreError::PreparedChunkSequenceOutOfRange);
        }
        let Ok(maximum_bytes) = usize::try_from(maximum_bytes) else {
            return self.fail(CoreError::ChunkTooLarge);
        };
        let Some(candidate_end) = self.drain_offset.checked_add(maximum_bytes) else {
            return self.fail(CoreError::ChunkTooLarge);
        };
        let (bytes, eof, end) = match self.output.as_ref() {
            Some(output) => {
                let end = output.len().min(candidate_end);
                (
                    output[self.drain_offset..end].to_vec(),
                    end == output.len(),
                    end,
                )
            }
            None => return self.fail(CoreError::Incomplete),
        };
        let chunk = PreparedChunk {
            kind: "preparedChunkMetadata",
            artifact_id,
            stream_id: descriptor_stream_id,
            sequence,
            byte_count: bytes.len() as u64,
            chunk_sha256: sha256_hex(&bytes),
            bytes,
            eof,
        };
        self.drain_offset = end;
        if eof {
            self.state = State::Drained;
        } else {
            let Some(next_sequence) = self.drain_sequence.checked_add(1) else {
                return self.fail(CoreError::PreparedChunkSequenceOutOfRange);
            };
            self.drain_sequence = next_sequence;
            self.state = State::Draining;
        }
        Ok(chunk)
    }

    pub fn finalize(&mut self, drained: &DrainedHashes) -> Result<Vec<u8>, CoreError> {
        if self.state != State::Drained {
            return self.terminal_error();
        }
        let descriptor = match self.descriptor.as_ref() {
            Some(descriptor) => descriptor.clone(),
            None => return self.fail(CoreError::Incomplete),
        };
        let plan_bytes = {
            let Some(input) = self.input.as_ref() else {
                return self.fail(CoreError::Incomplete);
            };
            let coherent = drained.kind == "drainedArtifactHashes"
                && drained.request_id == input.request_id
                && drained.artifacts.as_slice()
                    == [DrainedArtifactHash {
                        artifact_id: descriptor.artifact_id,
                        stream_id: descriptor.stream_id,
                        length: descriptor.length,
                        result_sha256: descriptor.result_sha256.clone(),
                    }];
            if !coherent {
                return self.fail(CoreError::DrainedHashMismatch);
            }
            let path = match selected_path(input) {
                Ok(path) => path,
                Err(error) => return self.fail(error),
            };
            let plan = match plan_value(input, &descriptor, &path) {
                Ok(plan) => plan,
                Err(error) => return self.fail(error),
            };
            match canonical_bytes(&plan) {
                Ok(bytes) => bytes,
                Err(error) => return self.fail(error),
            }
        };
        self.state = State::Finalized;
        self.release_captured_resources();
        Ok(plan_bytes)
    }

    pub fn cancel(&mut self) {
        if !matches!(self.state, State::Finalized | State::Failed) {
            self.state = State::Cancelled;
        }
        // Cancellation is idempotent and also guarantees cleanup if a caller uses it
        // defensively after another terminal transition.
        self.release_captured_resources();
    }

    pub const fn aggregate_bytes(&self) -> u64 {
        self.aggregate
    }

    fn ensure_state(&self, expected: State) -> Result<(), CoreError> {
        if self.state == expected {
            Ok(())
        } else {
            self.terminal_error()
        }
    }

    fn terminal_error<T>(&self) -> Result<T, CoreError> {
        Err(if self.state == State::Cancelled {
            CoreError::Cancelled
        } else {
            CoreError::SessionTerminal
        })
    }

    fn fail<T>(&mut self, error: CoreError) -> Result<T, CoreError> {
        self.state = State::Failed;
        self.release_captured_resources();
        Err(error)
    }

    fn release_captured_resources(&mut self) {
        self.input = None;
        self.streams = Vec::new();
        self.output = None;
        self.descriptor = None;
    }
}

fn validate_materialization(
    input: &MaterializationInput,
    byte_count: usize,
) -> Result<(), CoreError> {
    if byte_count > MAX_CONTROL_BYTES
        || input.control_byte_count == 0
        || input.control_byte_count > MAX_CONTROL_BYTES as u64
    {
        return Err(CoreError::ControlTooLarge);
    }
    if input.contract_version != MATERIALIZATION_INPUT_VERSION {
        return Err(CoreError::UnsupportedMaterializationInput);
    }
    if input.preparation_revision > i64::MAX as u64 {
        return Err(CoreError::IntegerOutOfRange);
    }
    validate_hash(&input.snapshot_hash)?;
    bounded_array(input.observations.len(), 0, 256)?;
    validate_observations(&input.observations)?;
    let preparation = PreparationInput {
        contract_version: PREPARATION_INPUT_VERSION,
        request_id: input.request_id,
        capture_source: input.capture_source.clone(),
        created_at_epoch_milliseconds: input.created_at_epoch_milliseconds,
        timezone: input.timezone.clone(),
        calendar: input.calendar.clone(),
        locale: input.locale.clone(),
        operation: input.operation.clone(),
        pins: input.pins.clone(),
        payloads: input.payloads.clone(),
        preset: input.preset.clone(),
        invocation: input.invocation.clone(),
    };
    validate_preparation(&preparation)?;
    let required = prepare(&canonical_bytes(&preparation)?)?;
    if input.preparation_revision != required.preparation_revision
        || input.snapshot_hash != required.snapshot_hash
        || input.observations.len() != required.observations.len()
        || input
            .observations
            .iter()
            .zip(&required.observations)
            .any(|(actual, expected)| {
                actual.id() != expected.id
                    || !matches!(
                        (actual, expected.kind),
                        (
                            ObservationResult::CandidateOccupancy { .. },
                            "candidateOccupancy"
                        ) | (ObservationResult::FrozenTemplate { .. }, "frozenTemplate")
                            | (ObservationResult::ExistingNote { .. }, "existingNote")
                    )
                    || match (actual, expected.kind) {
                        (
                            ObservationResult::ExistingNote {
                                status,
                                logical_path,
                                ..
                            },
                            "existingNote",
                        ) => {
                            expected.logical_path.as_ref() != Some(logical_path)
                                || (expected.required == Some(true) && status != "present")
                        }
                        _ => false,
                    }
            })
        || input.session.maximum_chunk_bytes != MAX_CHUNK_BYTES as u64
        || input.session.maximum_aggregate_observation_bytes != MAX_AGGREGATE_BYTES
        || input.session.input_ordering != "observation-list-then-sequence"
        || !input.session.single_seal
        || !input.session.single_finalize
    {
        return Err(CoreError::InvalidControl);
    }
    Ok(())
}

fn validate_observations(observations: &[ObservationResult]) -> Result<(), CoreError> {
    for observation in observations {
        match observation {
            ObservationResult::CandidateOccupancy {
                status,
                logical_paths,
                ordered_set_hash,
                ..
            } => {
                if status != "present" {
                    return Err(CoreError::InvalidEnum);
                }
                bounded_array(logical_paths.len(), 0, 256)?;
                for path in logical_paths {
                    bounded_array(path.len(), 1, 32)?;
                    validate_segments(path)?;
                }
                validate_hash(ordered_set_hash)?;
            }
            ObservationResult::FrozenTemplate {
                status,
                length,
                sha256,
                byte_stream_id,
                ..
            } => {
                if !matches!(status.as_str(), "present" | "absent") {
                    return Err(CoreError::InvalidEnum);
                }
                if *length > MAX_AGGREGATE_BYTES {
                    return Err(CoreError::IntegerOutOfRange);
                }
                validate_hash(sha256)?;
                let coherent = (status == "present" && byte_stream_id.is_some())
                    || (status == "absent"
                        && *length == 0
                        && sha256 == ZERO_HASH
                        && byte_stream_id.is_none());
                if !coherent {
                    return Err(CoreError::ObservationMismatch);
                }
            }
            ObservationResult::ExistingNote {
                status,
                logical_path,
                length,
                sha256,
                byte_stream_id,
                ..
            } => {
                if !matches!(status.as_str(), "present" | "absent") {
                    return Err(CoreError::InvalidEnum);
                }
                bounded_array(logical_path.len(), 1, 32)?;
                validate_segments(logical_path)?;
                if *length > MAX_AGGREGATE_BYTES {
                    return Err(CoreError::IntegerOutOfRange);
                }
                validate_hash(sha256)?;
                let coherent = (status == "present" && byte_stream_id.is_some())
                    || (status == "absent"
                        && *length == 0
                        && sha256 == ZERO_HASH
                        && byte_stream_id.is_none());
                if !coherent {
                    return Err(CoreError::ObservationMismatch);
                }
            }
            ObservationResult::StagedAssetMetadata {
                status,
                assets,
                ordered_set_hash,
                ..
            } => {
                if status != "present" {
                    return Err(CoreError::InvalidEnum);
                }
                bounded_array(assets.len(), 1, 128)?;
                validate_hash(ordered_set_hash)?;
                for asset in assets {
                    bounded_string(&asset.media_type, 1, 127)?;
                    if asset.length > 1_073_741_824 {
                        return Err(CoreError::IntegerOutOfRange);
                    }
                    validate_hash(&asset.sha256)?;
                }
            }
        }
    }
    Ok(())
}

fn selected_path(input: &MaterializationInput) -> Result<Vec<String>, CoreError> {
    let prep = PreparationInput {
        contract_version: 1,
        request_id: input.request_id,
        capture_source: input.capture_source.clone(),
        created_at_epoch_milliseconds: input.created_at_epoch_milliseconds,
        timezone: input.timezone.clone(),
        calendar: input.calendar.clone(),
        locale: input.locale.clone(),
        operation: input.operation.clone(),
        pins: input.pins.clone(),
        payloads: input.payloads.clone(),
        preset: input.preset.clone(),
        invocation: input.invocation.clone(),
    };
    let candidates = path_candidates(&prep)?;
    if input.operation != "newNote" {
        return candidates.into_iter().next().ok_or(CoreError::InvalidPath);
    }
    let occupied = input
        .observations
        .iter()
        .find_map(|item| match item {
            ObservationResult::CandidateOccupancy { logical_paths, .. } => Some(logical_paths),
            _ => None,
        })
        .ok_or(CoreError::ObservationMismatch)?;
    let occupied: BTreeSet<_> = occupied.iter().cloned().collect();
    candidates
        .into_iter()
        .find(|candidate| !occupied.contains(candidate))
        .ok_or(CoreError::InvalidPath)
}

fn materialize_buffered(
    input: &MaterializationInput,
    template: Option<&BufferedObservation>,
    existing_note: Option<&BufferedObservation>,
) -> Result<(Vec<String>, Vec<u8>), CoreError> {
    let existing_bytes = match existing_note {
        None => None,
        Some(BufferedObservation::Bytes(bytes)) => Some(bytes.as_slice()),
        Some(BufferedObservation::Uniform { .. }) => {
            return Err(CoreError::InvalidObservationStream);
        }
    };
    match template {
        None => materialize(input, None, existing_bytes),
        Some(BufferedObservation::Bytes(bytes)) => materialize(input, Some(bytes), existing_bytes),
        Some(BufferedObservation::Uniform { byte: None, .. }) => {
            materialize(input, Some(&[]), existing_bytes)
        }
        Some(BufferedObservation::Uniform {
            byte: Some(b'\n' | b'\r' | b'\x0b' | b'\x0c'),
            ..
        }) => {
            // A uniform ASCII newline template is removed by the production
            // boundary-newline policy. Preserve that exact result without
            // retaining or expanding a potentially 256 MiB observation.
            materialize(input, Some(&[]), existing_bytes)
        }
        Some(BufferedObservation::Uniform {
            byte: Some(byte),
            length,
        }) => {
            if !byte.is_ascii() {
                return Err(CoreError::InvalidRendering);
            }
            // Compute the bytes that cannot be removed by template normalization before
            // expanding a potentially 256 MiB observation. A repeated non-newline byte
            // contributes its full length to the final document.
            let (_, unavoidable) = materialize(input, None, existing_bytes)?;
            ensure_uniform_materialization_fits(*length, unavoidable.len())?;
            let mut expanded = Vec::new();
            expanded
                .try_reserve_exact(*length)
                .map_err(|_| CoreError::AggregateTooLarge)?;
            expanded.resize(*length, *byte);
            materialize(input, Some(&expanded), existing_bytes)
        }
    }
}

fn ensure_uniform_materialization_fits(
    uniform_length: usize,
    unavoidable_length: usize,
) -> Result<(), CoreError> {
    let materialized_length = (uniform_length as u64)
        .checked_add(unavoidable_length as u64)
        .ok_or(CoreError::AggregateTooLarge)?;
    if materialized_length > MAX_AGGREGATE_BYTES {
        Err(CoreError::AggregateTooLarge)
    } else {
        Ok(())
    }
}

fn render_payload_entry(input: &MaterializationInput) -> Result<String, CoreError> {
    let mut blocks = Vec::new();
    for payload in &input.payloads {
        match payload {
            Payload::Text { text, .. } => {
                let text = text.trim_matches(is_foundation_newline);
                if !text.trim().is_empty() {
                    blocks.push(text.to_owned());
                }
            }
            Payload::Link { url, label, .. } => {
                let scheme = url
                    .split_once(':')
                    .map(|(scheme, _)| scheme.to_ascii_lowercase());
                if !matches!(scheme.as_deref(), Some("http" | "https")) {
                    return Err(CoreError::InvalidRendering);
                }
                let url = swift_url_absolute_string(url)?;
                let label = if label.trim().is_empty() {
                    url.as_str()
                } else {
                    label.trim()
                };
                blocks.push(format!("[{}]({})", escape_label(label), escape_url(&url)));
            }
            // Android owns the immutable staged bytes and commits them before the note.
            // The text payload already contains the requested Markdown reference; the
            // shared core validates the descriptor but never receives or duplicates bytes.
            Payload::Asset { .. } => {}
        }
    }
    if blocks.is_empty() && input.preset.metadata_policy.transcript_property.is_none() {
        return Err(CoreError::InvalidRendering);
    }
    Ok(blocks.join("\n\n"))
}

fn apply_capture_metadata(
    input: &MaterializationInput,
    frontmatter: &mut Vec<String>,
    mut body: String,
) -> Result<String, CoreError> {
    let metadata_scope = input
        .preset
        .metadata_policy
        .scope
        .as_deref()
        .unwrap_or("document");
    if metadata_scope == "document" && input.preset.metadata_policy.frontmatter_mode == "merge" {
        for field in &input.preset.metadata_policy.ordered_fields {
            let line = format!("{}: {}", yaml_key(&field.name), yaml_scalar(&field.value));
            if frontmatter_entry_key(&line).is_some_and(|key| {
                frontmatter
                    .iter()
                    .any(|existing| frontmatter_entry_key(existing) == Some(key))
            }) {
                continue;
            }
            frontmatter.push(line);
        }
    } else if metadata_scope == "entry" && !input.preset.metadata_policy.ordered_fields.is_empty() {
        let inline_fields = input
            .preset
            .metadata_policy
            .ordered_fields
            .iter()
            .map(|field| {
                format!(
                    "{}:: {}",
                    field.name,
                    field.value.replace(['\n', '\r'], " ")
                )
            })
            .collect::<Vec<_>>()
            .join("\n");
        body = if body.trim().is_empty() {
            inline_fields
        } else {
            format!("{inline_fields}\n{body}")
        };
    }
    if let Some(location) = render_location_metadata(input, metadata_scope)? {
        if metadata_scope == "document" {
            frontmatter.extend(location.document_lines);
        } else if !location.inline_lines.is_empty() {
            let inline = location.inline_lines.join("\n");
            body = if body.trim().is_empty() {
                inline
            } else {
                format!("{inline}\n{body}")
            };
        }
    }
    if let Some(property) = &input.preset.metadata_policy.transcript_property {
        // JSON strings are YAML strings: never interpret dictated text as YAML syntax.
        replace_transcript_property(frontmatter, property)?;
    }
    Ok(body)
}

fn render_capture_block(
    input: &MaterializationInput,
    template: Option<&[u8]>,
) -> Result<(Vec<String>, String), CoreError> {
    let entry = render_payload_entry(input)?;
    let rendered_template = if let Some(template) = template {
        let template = std::str::from_utf8(template).map_err(|_| CoreError::InvalidRendering)?;
        Some(render_tokens_for_input(template, input)?)
    } else {
        None
    };
    let prefix = normalize_newlines(rendered_template.as_deref().unwrap_or_default());
    let normalized_entry = trim_boundary_newlines(&normalize_newlines(&entry));
    let (mut frontmatter, prefix_body) = split_leading_frontmatter(&prefix);
    let route_prefix = render_tokens_for_input(
        input
            .preset
            .route_policy
            .entry_prefix
            .as_deref()
            .unwrap_or_default(),
        input,
    )?;
    let route_suffix = render_tokens_for_input(
        input
            .preset
            .route_policy
            .entry_suffix
            .as_deref()
            .unwrap_or_default(),
        input,
    )?;
    let mut body = format!(
        "{prefix_body}{}{normalized_entry}{}",
        normalize_newlines(&route_prefix),
        normalize_newlines(&route_suffix)
    );
    body = apply_capture_metadata(input, &mut frontmatter, body)?;
    let mut capture_block = trim_boundary_newlines(&body);
    if input.preset.retry_marker_policy == "voxCaptureCommentV1" {
        let marker = format!("<!-- vox-capture:{} -->", input.request_id.hyphenated());
        capture_block = if capture_block.trim().is_empty() {
            marker
        } else {
            format!("{capture_block}\n\n{marker}")
        };
    } else if input.preset.retry_marker_policy != "none" {
        return Err(CoreError::InvalidRendering);
    }
    Ok((frontmatter, capture_block))
}

pub fn materialize(
    input: &MaterializationInput,
    template: Option<&[u8]>,
    existing_note: Option<&[u8]>,
) -> Result<(Vec<String>, Vec<u8>), CoreError> {
    let path = selected_path(input)?;
    let (frontmatter, capture_block) = render_capture_block(input, template)?;
    let mut document = if input.operation == "newNote" || existing_note.is_none() {
        if input.operation != "newNote" && input.operation != "rollingNote" {
            return Err(CoreError::ObservationMismatch);
        }
        assemble_markdown(&frontmatter, &capture_block)
    } else {
        let existing = std::str::from_utf8(existing_note.ok_or(CoreError::ObservationMismatch)?)
            .map_err(|_| CoreError::InvalidRendering)?;
        let normalized_existing = normalize_newlines(existing);
        let marker = format!("<!-- vox-capture:{} -->", input.request_id.hyphenated());
        if input.preset.retry_marker_policy == "voxCaptureCommentV1"
            && normalized_existing.contains(&marker)
        {
            normalized_existing
        } else {
            let (mut existing_frontmatter, existing_body) =
                split_leading_frontmatter(&normalized_existing);
            // A body that starts right under its front matter keeps that
            // boundary tight; the core never adds a blank line the user removed.
            let had_frontmatter = !existing_frontmatter.is_empty();
            let tight_frontmatter_boundary = had_frontmatter
                && !existing_body.trim().is_empty()
                && !existing_body
                    .split('\n')
                    .next()
                    .unwrap_or("")
                    .trim_matches([' ', '\t'])
                    .is_empty();
            merge_frontmatter(&mut existing_frontmatter, &frontmatter);
            if let Some(property) = &input.preset.metadata_policy.transcript_property {
                replace_transcript_property(&mut existing_frontmatter, property)?;
            }
            let placement = match input.operation.as_str() {
                "existingNoteAppend" => "append",
                "existingNotePrepend" => "prepend",
                "existingNoteHeading" => "beneathHeading",
                "rollingNote" => input
                    .preset
                    .route_policy
                    .placement
                    .as_deref()
                    .unwrap_or("append"),
                _ => return Err(CoreError::UnsupportedOperation),
            };
            // Mirrors the Apple editor: a list item stays tight under front matter
            // when it is prepended, starts an empty body, or the list already started there.
            let compact_list_start = (placement == "prepend"
                && list_item_marker(first_line(&capture_block)).is_some())
                || existing_body.trim().is_empty()
                || (had_frontmatter && list_item_marker(first_line(&existing_body)).is_some());
            let edited_body = match placement {
                "append" => join_markdown_blocks(&[&existing_body, &capture_block]),
                "prepend" => join_markdown_blocks_with(
                    &[&capture_block, &existing_body],
                    // Prose entries sit directly above the older content; list and
                    // task entries keep the list/paragraph boundary (Apple editor).
                    list_item_marker(first_line(&capture_block))
                        .is_none()
                        .then_some("\n"),
                ),
                "beneathHeading" => insert_beneath_heading(
                    &existing_body,
                    &capture_block,
                    input
                        .preset
                        .route_policy
                        .heading_title
                        .as_deref()
                        .ok_or(CoreError::InvalidControl)?,
                    input
                        .preset
                        .route_policy
                        .heading_level
                        .ok_or(CoreError::InvalidControl)?,
                    input
                        .preset
                        .route_policy
                        .missing_heading_behavior
                        .as_deref()
                        .ok_or(CoreError::InvalidControl)?,
                    input
                        .preset
                        .route_policy
                        .heading_position
                        .as_deref()
                        .unwrap_or("top"),
                )?,
                _ => return Err(CoreError::InvalidEnum),
            };
            assemble_markdown_with_boundary(
                &existing_frontmatter,
                &edited_body,
                tight_frontmatter_boundary,
                compact_list_start,
            )
        }
    };
    if input.preset.metadata_policy.final_newline && !document.ends_with('\n') {
        document.push('\n');
    }
    if document.len() as u64 > MAX_AGGREGATE_BYTES {
        return Err(CoreError::AggregateTooLarge);
    }
    Ok((path, document.into_bytes()))
}

fn join_markdown_blocks(blocks: &[&str]) -> String {
    join_markdown_blocks_with(blocks, None)
}

/// `separator` overrides the seam separator (used by prose prepends, which sit
/// one newline above the older content like the Apple editor).
fn join_markdown_blocks_with(blocks: &[&str], separator: Option<&'static str>) -> String {
    let blocks = blocks
        .iter()
        .map(|block| trim_boundary_newlines(block))
        .filter(|block| !block.is_empty())
        .collect::<Vec<_>>();
    let mut joined = String::new();
    for (index, block) in blocks.iter().enumerate() {
        if index > 0 {
            joined
                .push_str(separator.unwrap_or_else(|| block_separator(&blocks[index - 1], block)));
        }
        joined.push_str(block);
    }
    joined
}

/// The Apple editor's insertion seam: adjacent list items with an identical
/// marker (indentation, bullet, checkbox presence) join with one newline, and a
/// heading keeps a list item tight beneath it. Everything else is a paragraph.
fn block_separator(before: &str, after: &str) -> &'static str {
    let Some(next) = list_item_marker(first_line(after)) else {
        return "\n\n";
    };
    let Some(previous) = last_markdown_line(before) else {
        return "\n\n";
    };
    let indent = previous.bytes().take_while(|byte| *byte == b' ').count();
    let is_heading = indent <= 3 && previous[indent..].starts_with('#') && is_atx_heading(previous);
    if list_item_marker(previous) == Some(next) || is_heading {
        "\n"
    } else {
        "\n\n"
    }
}

#[derive(Debug, PartialEq, Eq)]
struct ListItemMarker {
    indentation: usize,
    bullet: char,
    /// Checked and unchecked tasks are one list; a plain bullet is another.
    has_checkbox: bool,
}

fn list_item_marker(line: &str) -> Option<ListItemMarker> {
    let indentation = line.bytes().take_while(|byte| *byte == b' ').count();
    if indentation > 3 {
        return None; // Four spaces is indented code.
    }
    let unindented = &line[indentation..];
    let bullet = unindented.chars().next()?;
    if !matches!(bullet, '-' | '*' | '+') {
        return None;
    }
    let after_bullet = &unindented[1..];
    if !after_bullet.starts_with([' ', '\t']) {
        return None;
    }
    let padding = after_bullet
        .bytes()
        .take_while(|byte| *byte == b' ' || *byte == b'\t')
        .collect::<Vec<_>>();
    let mut content_column = indentation + 1;
    for byte in &padding {
        content_column += if *byte == b'\t' {
            4 - content_column % 4
        } else {
            1
        };
    }
    // Five or more columns after a bullet starts indented code, not a list item.
    if content_column - indentation - 1 > 4 {
        return None;
    }
    let content = &after_bullet[padding.len()..];
    if content.is_empty() {
        return None; // A bare bullet is not a text-bearing item.
    }
    let has_checkbox = ["[ ]", "[x]", "[X]"]
        .iter()
        .any(|checkbox| content.starts_with(checkbox))
        && (content.len() == 3 || content[3..].starts_with([' ', '\t']));
    Some(ListItemMarker {
        indentation,
        bullet,
        has_checkbox,
    })
}

fn first_line(markdown: &str) -> &str {
    markdown.split('\n').next().unwrap_or("")
}

fn is_atx_heading(line: &str) -> bool {
    let leading = line.trim_start_matches([' ', '\t']);
    let level = leading.bytes().take_while(|byte| *byte == b'#').count();
    (1..=6).contains(&level) && leading[level..].starts_with([' ', '\t'])
}

fn fence_delimiter(line: &str) -> Option<(char, usize)> {
    let leading = line.bytes().take_while(|byte| *byte == b' ').count();
    if leading > 3 {
        return None;
    }
    let trimmed = &line[leading..];
    let character = trimmed.chars().next().filter(|c| *c == '`' || *c == '~')?;
    let count = trimmed.chars().take_while(|c| *c == character).count();
    (count >= 3).then_some((character, count))
}

/// The last line outside any code fence or HTML comment. A seam next to an open
/// fence, a comment or a raw HTML block is never compacted.
fn last_markdown_line(markdown: &str) -> Option<&str> {
    let mut fence: Option<(char, usize)> = None;
    let mut in_comment = false;
    let mut last = None;
    for line in markdown.split('\n') {
        if let Some((open, minimum)) = fence {
            if let Some((character, count)) = fence_delimiter(line) {
                let trimmed = line.trim_matches([' ', '\t']);
                if character == open
                    && count >= minimum
                    && trimmed[count..].trim_matches([' ', '\t']).is_empty()
                {
                    fence = None;
                }
            }
            last = None;
            continue;
        }
        if !in_comment {
            if let Some(delimiter) = fence_delimiter(line) {
                fence = Some(delimiter);
                last = None;
                continue;
            }
            let trimmed = line.trim_matches([' ', '\t']);
            if trimmed.starts_with('<') && !trimmed.starts_with("<!--") {
                return None;
            }
        }
        let mut rest = line;
        loop {
            let needle = if in_comment { "-->" } else { "<!--" };
            match rest.find(needle) {
                Some(index) => {
                    in_comment = !in_comment;
                    rest = &rest[index + needle.len()..];
                }
                None => break,
            }
        }
        last = if in_comment { None } else { Some(line) };
    }
    last
}

fn insert_beneath_heading(
    body: &str,
    capture_block: &str,
    title: &str,
    level: u8,
    missing_behavior: &str,
    position: &str,
) -> Result<String, CoreError> {
    if !(1..=6).contains(&level) {
        return Err(CoreError::IntegerOutOfRange);
    }
    let lines = body.split('\n').collect::<Vec<_>>();
    let mut fence: Option<(u8, usize)> = None;
    for (index, line) in lines.iter().enumerate() {
        let leading = line.trim_start_matches([' ', '\t']);
        let first = leading.as_bytes().first().copied();
        if matches!(first, Some(b'`' | b'~')) {
            let character = first.unwrap_or_default();
            let count = leading
                .bytes()
                .take_while(|byte| *byte == character)
                .count();
            if count >= 3 {
                fence = match fence {
                    Some((open, minimum)) if open == character && count >= minimum => None,
                    None => Some((character, count)),
                    current => current,
                };
                continue;
            }
        }
        if fence.is_some() {
            continue;
        }
        let hashes = leading.bytes().take_while(|byte| *byte == b'#').count();
        if hashes != level as usize || !leading[hashes..].starts_with([' ', '\t']) {
            continue;
        }
        let heading_title = leading[hashes..].trim().trim_end_matches('#').trim();
        if heading_title == title {
            let mut insertion = index + 1;
            if position == "bottom" {
                let mut section_fence: Option<(u8, usize)> = None;
                insertion = lines.len();
                for (next, line) in lines.iter().enumerate().skip(index + 1) {
                    let leading = line.trim_start_matches([' ', '\t']);
                    let first = leading.as_bytes().first().copied();
                    if matches!(first, Some(b'`' | b'~')) {
                        let character = first.unwrap_or_default();
                        let count = leading.bytes().take_while(|b| *b == character).count();
                        if count >= 3 {
                            section_fence = match section_fence {
                                Some((open, minimum)) if open == character && count >= minimum => {
                                    None
                                }
                                None => Some((character, count)),
                                current => current,
                            };
                            continue;
                        }
                    }
                    if section_fence.is_some() {
                        continue;
                    }
                    let hashes = leading.bytes().take_while(|b| *b == b'#').count();
                    if (1..=level as usize).contains(&hashes)
                        && leading[hashes..].starts_with([' ', '\t'])
                    {
                        insertion = next;
                        break;
                    }
                }
            } else if position != "top" {
                return Err(CoreError::InvalidEnum);
            }
            let before = lines[..insertion].join("\n");
            let after = lines.get(insertion..).unwrap_or_default().join("\n");
            return Ok(join_markdown_blocks(&[&before, capture_block, &after]));
        }
    }
    match missing_behavior {
        "create" => Ok(join_markdown_blocks(&[
            body,
            &format!("{} {}", "#".repeat(level as usize), title),
            capture_block,
        ])),
        "fail" => Err(CoreError::HeadingNotFound),
        _ => Err(CoreError::InvalidEnum),
    }
}

fn normalize_newlines(value: &str) -> String {
    value.replace("\r\n", "\n").replace('\r', "\n")
}

fn trim_boundary_newlines(value: &str) -> String {
    value.trim_matches(is_foundation_newline).to_owned()
}

fn is_foundation_newline(character: char) -> bool {
    matches!(
        character,
        '\u{000a}' | '\u{000b}' | '\u{000c}' | '\u{000d}' | '\u{0085}' | '\u{2028}' | '\u{2029}'
    )
}

fn split_leading_frontmatter(markdown: &str) -> (Vec<String>, String) {
    let lines = markdown.split('\n').collect::<Vec<_>>();
    if lines.first() != Some(&"---") {
        return (Vec::new(), markdown.to_owned());
    }
    let Some(closing) = lines
        .iter()
        .enumerate()
        .skip(1)
        .find_map(|(index, line)| (*line == "---").then_some(index))
    else {
        return (Vec::new(), markdown.to_owned());
    };
    let frontmatter = lines[1..closing]
        .iter()
        .map(|line| (*line).to_owned())
        .collect::<Vec<_>>();
    if !frontmatter
        .iter()
        .any(|line| frontmatter_entry_key(line).is_some())
    {
        return (Vec::new(), markdown.to_owned());
    }
    let body = if closing + 1 < lines.len() {
        lines[closing + 1..].join("\n")
    } else {
        String::new()
    };
    (frontmatter, body)
}

fn frontmatter_entry_key(line: &str) -> Option<&str> {
    if line.starts_with([' ', '\t', '#']) {
        return None;
    }
    let (key, _) = line.split_once(':')?;
    let key = key.trim();
    (!key.is_empty()).then_some(key)
}

fn merge_frontmatter(existing: &mut Vec<String>, incoming: &[String]) {
    let mut index = 0;
    while index < incoming.len() {
        let start = index;
        index += 1;
        while index < incoming.len() && frontmatter_entry_key(&incoming[index]).is_none() {
            index += 1;
        }
        let group = &incoming[start..index];
        let Some(key) = frontmatter_entry_key(&group[0]) else {
            continue;
        };
        let Some(existing_start) = existing
            .iter()
            .position(|line| frontmatter_entry_key(line) == Some(key))
        else {
            existing.extend(group.iter().cloned());
            continue;
        };
        // Collection metadata is request keyed. Appending another list item is
        // safe and preserves earlier rolling-note entries; scalar collisions
        // retain the existing document value.
        if group.len() > 1 && group[1].trim_start().starts_with("- ") {
            let mut insertion = existing_start + 1;
            while insertion < existing.len()
                && frontmatter_entry_key(&existing[insertion]).is_none()
            {
                insertion += 1;
            }
            existing.splice(insertion..insertion, group[1..].iter().cloned());
        }
    }
}

fn replace_transcript_property(
    frontmatter: &mut Vec<String>,
    property: &TranscriptProperty,
) -> Result<(), CoreError> {
    // Replace all old values, including indented multiline continuations.
    while let Some(start) = frontmatter.iter().position(|line| {
        frontmatter_entry_key(line)
            .is_some_and(|key| key.trim_matches(['\'', '"']) == property.name)
    }) {
        let mut end = start + 1;
        while end < frontmatter.len() && frontmatter_entry_key(&frontmatter[end]).is_none() {
            end += 1;
        }
        frontmatter.drain(start..end);
    }
    let quoted = serde_json::to_string(&property.value).map_err(|_| CoreError::Serialization)?;
    frontmatter.push(format!("{}: {}", yaml_key(&property.name), quoted));
    Ok(())
}

fn assemble_markdown(frontmatter: &[String], body: &str) -> String {
    assemble_markdown_with_boundary(frontmatter, body, false, false)
}

fn assemble_markdown_with_boundary(
    frontmatter: &[String],
    body: &str,
    tight: bool,
    compact_list_start: bool,
) -> String {
    let body = trim_boundary_newlines(body);
    if frontmatter.is_empty() {
        body
    } else {
        let block = format!("---\n{}\n---", frontmatter.join("\n"));
        if body.trim().is_empty() {
            block
        } else {
            let separator =
                if tight || (compact_list_start && list_item_marker(first_line(&body)).is_some()) {
                    "\n"
                } else {
                    "\n\n"
                };
            format!("{block}{separator}{body}")
        }
    }
}

fn escape_label(value: &str) -> String {
    value
        .replace('\\', "\\\\")
        .replace('[', "\\[")
        .replace(']', "\\]")
        .replace('\n', " ")
}

fn escape_url(value: &str) -> String {
    value.replace('(', "%28").replace(')', "%29")
}

fn swift_url_absolute_string(value: &str) -> Result<String, CoreError> {
    let mut output = String::with_capacity(value.len());
    for byte in value.as_bytes() {
        if byte.is_ascii() {
            if byte.is_ascii_control() || *byte == b' ' {
                return Err(CoreError::InvalidRendering);
            }
            output.push(char::from(*byte));
        } else {
            use std::fmt::Write as _;
            write!(output, "%{byte:02X}").map_err(|_| CoreError::Serialization)?;
        }
    }
    Ok(output)
}

fn yaml_key(value: &str) -> String {
    if value
        .chars()
        .all(|ch| ch.is_alphanumeric() || matches!(ch, '_' | '-'))
    {
        value.to_owned()
    } else {
        yaml_scalar(value)
    }
}

fn yaml_scalar(value: &str) -> String {
    let trimmed = value.trim();
    if (trimmed.starts_with('[') && trimmed.ends_with(']'))
        || (trimmed.starts_with('{') && trimmed.ends_with('}'))
        || matches!(
            trimmed.to_ascii_lowercase().as_str(),
            "true" | "false" | "null" | "~"
        )
        || trimmed.parse::<f64>().is_ok()
    {
        trimmed.to_owned()
    } else {
        format!(
            "\"{}\"",
            value
                .replace('\\', "\\\\")
                .replace('"', "\\\"")
                .replace('\n', "\\n")
                .replace('\r', "\\r")
        )
    }
}

fn plan_value(
    input: &MaterializationInput,
    descriptor: &ArtifactDescriptor,
    path: &[String],
) -> Result<Value, CoreError> {
    let marker = if input.preset.retry_marker_policy == "voxCaptureCommentV1" {
        json!({"placement":"entrySuffixBeforeFinalNewline","policy":"voxCaptureCommentV1","syntax":"<!-- vox-capture:{lowercase-uuid} -->"})
    } else {
        json!({"placement":"none","policy":"none","syntax":""})
    };
    let existing_sha = input
        .observations
        .iter()
        .find_map(|observation| match observation {
            ObservationResult::ExistingNote { status, sha256, .. } if status == "present" => {
                Some(sha256.clone())
            }
            _ => None,
        });
    let replaces_existing = existing_sha.is_some();
    let expected_policy = if replaces_existing {
        "hashMatch"
    } else {
        "absent"
    };
    let write_mode = if replaces_existing {
        "replace"
    } else {
        "create"
    };
    let diagnostics = if replaces_existing {
        json!([{"code":"existingNoteMutated","fieldPath":"$.observations","severity":"info"}])
    } else {
        json!([{"code":"materialized","fieldPath":"$","severity":"info"}])
    };
    let mut value = json!({
        "artifacts": [{
            "artifactID": descriptor.artifact_id,
            "commitSequence": 0,
            "equivalenceRule": "exactBytes",
            "expectedExistingPolicy": expected_policy,
            "expectedExistingSHA256": existing_sha.clone(),
            "expectedOriginalSHA256": existing_sha,
            "journalFrontier": "noteVerified",
            "kind": "note",
            "logicalPath": path,
            "mediaType": descriptor.media_type,
            "operationID": descriptor.operation_id,
            "preparedStreamID": descriptor.stream_id,
            "receiptKind": "noteCommit",
            "resultLength": descriptor.length,
            "resultSHA256": descriptor.result_sha256,
            "writeMode": write_mode
        }],
        "contractVersion": ARTIFACT_PLAN_VERSION,
        "diagnostics": diagnostics,
        "operation": input.operation,
        "pins": input.pins,
        "planHash": ZERO_HASH,
        "preparedByteDelivery": {"finalJSONDuplicatesBytes":false,"maximumChunkBytes":MAX_CHUNK_BYTES,"mode":"drainedImmutableArtifacts"},
        "requestID": input.request_id,
        "retryMarker": marker,
        "warnings": []
    });
    let hash = sha256_hex(&canonical_bytes(&value)?);
    value["planHash"] = Value::String(hash);
    Ok(value)
}

pub fn operation_id(
    request_id: Uuid,
    commit_sequence: u32,
    operation: &str,
) -> Result<Uuid, CoreError> {
    derived_uuid(
        "vox.operation.v1",
        &json!({"commitSequence":commit_sequence,"operation":operation,"requestID":request_id}),
    )
}

pub fn artifact_id(
    operation_id: Uuid,
    kind: &str,
    logical_path: &[String],
) -> Result<Uuid, CoreError> {
    derived_uuid(
        "vox.artifact.v1",
        &json!({"kind":kind,"logicalPath":logical_path,"operationID":operation_id}),
    )
}

pub fn stream_id(
    artifact_id: Uuid,
    result_length: u64,
    result_sha256: &str,
) -> Result<Uuid, CoreError> {
    derived_uuid(
        "vox.stream.v1",
        &json!({"artifactID":artifact_id,"resultLength":result_length,"resultSHA256":result_sha256}),
    )
}

fn derived_uuid(domain: &str, preimage: &Value) -> Result<Uuid, CoreError> {
    let mut name = Vec::with_capacity(domain.len() + 1 + 256);
    name.extend_from_slice(domain.as_bytes());
    name.push(0);
    name.extend_from_slice(&canonical_bytes(preimage)?);
    // Contract UUIDv5 hashes namespace bytes plus the entire domain/NUL/preimage name.
    Ok(Uuid::new_v5(&UUID_NAMESPACE, &name))
}

pub fn sha256_hex(bytes: &[u8]) -> String {
    hex_lower(&Sha256::digest(bytes))
}

fn hex_lower(bytes: &[u8]) -> String {
    use std::fmt::Write as _;
    let mut out = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        let _ = write!(out, "{b:02x}");
    }
    out
}

pub fn canonical_bytes<T: Serialize>(value: &T) -> Result<Vec<u8>, CoreError> {
    let value = serde_json::to_value(value).map_err(|_| CoreError::Serialization)?;
    let value = sorted_value(value);
    let mut bytes = serde_json::to_vec_pretty(&value).map_err(|_| CoreError::Serialization)?;
    bytes.push(b'\n');
    Ok(bytes)
}

fn sorted_value(value: Value) -> Value {
    match value {
        Value::Object(object) => {
            let mut sorted = BTreeMap::new();
            for (key, value) in object {
                sorted.insert(key, sorted_value(value));
            }
            Value::Object(sorted.into_iter().collect::<Map<String, Value>>())
        }
        Value::Array(values) => Value::Array(values.into_iter().map(sorted_value).collect()),
        other => other,
    }
}

pub fn parse_control<T: for<'de> Deserialize<'de> + Serialize>(
    bytes: &[u8],
) -> Result<T, CoreError> {
    if bytes.len() > MAX_CONTROL_BYTES {
        return Err(CoreError::ControlTooLarge);
    }
    let parsed: T = serde_json::from_slice(bytes).map_err(|error| classify_json_error(&error))?;
    if canonical_bytes(&parsed)? != bytes {
        return Err(CoreError::NonCanonicalControl);
    }
    Ok(parsed)
}

fn classify_json_error(error: &serde_json::Error) -> CoreError {
    let message = error.to_string();
    if message.contains("unknown field") {
        CoreError::UnknownField
    } else {
        CoreError::InvalidControl
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn retained_input(request_id: Uuid) -> MaterializationInput {
        MaterializationInput {
            contract_version: MATERIALIZATION_INPUT_VERSION,
            request_id,
            capture_source: "app".to_owned(),
            created_at_epoch_milliseconds: 0,
            timezone: "UTC".to_owned(),
            calendar: "gregorian".to_owned(),
            locale: "en-US".to_owned(),
            operation: "newNote".to_owned(),
            pins: Pins {
                core_version: CORE_VERSION.to_owned(),
                renderer_revision: RENDERER_REVISION.to_owned(),
                profile_id: PROFILE_ID.to_owned(),
                profile_version: PROFILE_VERSION,
                model_profile_id: None,
                model_revision: None,
            },
            payloads: vec![Payload::Text {
                id: Uuid::parse_str("55555555-5555-4555-8555-555555555555").unwrap(),
                text: "captured payload".to_owned(),
            }],
            preset: Preset {
                id: Uuid::parse_str("66666666-6666-4666-8666-666666666666").unwrap(),
                revision: 1,
                snapshot_hash: ZERO_HASH.to_owned(),
                template_freeze_point: "firstPreparation".to_owned(),
                retry_marker_policy: "none".to_owned(),
                route_policy: RoutePolicy {
                    logical_folder: vec!["Inbox".to_owned()],
                    note_name_template: "note".to_owned(),
                    extension_policy: "markdownDotMd".to_owned(),
                    collision_policy: "deterministicSuffix".to_owned(),
                    attachment_folder: vec![],
                    entry_prefix: None,
                    entry_suffix: None,
                    rolling_period: None,
                    placement: None,
                    heading_title: None,
                    heading_level: None,
                    missing_heading_behavior: None,
                    heading_position: None,
                },
                metadata_policy: MetadataPolicy {
                    transcript_property: None,
                    frontmatter_mode: "merge".to_owned(),
                    ordered_fields: vec![],
                    template_policy: "frozenObservation".to_owned(),
                    line_ending: "lf".to_owned(),
                    final_newline: false,
                    scope: None,
                },
                destination_policy: DestinationPolicy {
                    capability_reference: "synthetic".to_owned(),
                    capability_class: "userVault".to_owned(),
                    expected_case_sensitivity: "sensitive".to_owned(),
                },
                location_policy: None,
            },
            preparation_revision: 1,
            snapshot_hash: ZERO_HASH.to_owned(),
            control_byte_count: 1,
            observations: vec![ObservationResult::CandidateOccupancy {
                observation_id: Uuid::nil(),
                status: "present".to_owned(),
                logical_paths: vec![],
                ordered_set_hash: ZERO_HASH.to_owned(),
            }],
            session: SessionPolicy {
                maximum_chunk_bytes: MAX_CHUNK_BYTES as u64,
                maximum_aggregate_observation_bytes: MAX_AGGREGATE_BYTES,
                input_ordering: "observation-list-then-sequence".to_owned(),
                single_seal: true,
                single_finalize: true,
            },
            invocation: Invocation {
                sequence: 1,
                origin_recording_id: None,
                location_outcome: "notRequested".to_owned(),
                location_attempted_at_epoch_milliseconds: None,
                location_unavailable_reason: None,
                location_label_observation: None,
                location_snapshot: None,
            },
        }
    }

    fn retained_session(state: State) -> MaterializationSession {
        let request_id = Uuid::parse_str("11111111-1111-4111-8111-111111111111").unwrap();
        let descriptor = ArtifactDescriptor {
            artifact_id: Uuid::parse_str("22222222-2222-4222-8222-222222222222").unwrap(),
            operation_id: Uuid::parse_str("33333333-3333-4333-8333-333333333333").unwrap(),
            stream_id: Uuid::parse_str("44444444-4444-4444-8444-444444444444").unwrap(),
            commit_sequence: 0,
            kind: "note",
            media_type: "text/markdown; charset=utf-8",
            length: 16,
            result_sha256: ZERO_HASH.to_owned(),
            receipt_kind: "noteCommit",
        };
        MaterializationSession {
            input: Some(retained_input(request_id)),
            state,
            streams: vec![InputStream {
                id: Uuid::nil(),
                kind: "frozenTemplate",
                expected_length: 16,
                expected_sha256: ZERO_HASH.to_owned(),
                length: 16,
                hasher: Sha256::new(),
                template: Some(BufferedObservation::Bytes(b"captured template".to_vec())),
                next_sequence: 1,
                eof: true,
            }],
            next_stream: 1,
            aggregate: 16,
            output: Some(b"captured output".to_vec()),
            descriptor: Some(descriptor),
            drain_offset: 16,
            drain_sequence: 0,
        }
    }

    fn assert_captured_resources_released(session: &MaterializationSession) {
        assert!(session.input.is_none());
        assert!(session.streams.is_empty());
        assert!(session.output.is_none());
        assert!(session.descriptor.is_none());
    }

    fn mutation_input(operation: &str) -> MaterializationInput {
        let mut input = retained_session(State::Input).input.take().unwrap();
        input.operation = operation.to_owned();
        input.preset.route_policy.collision_policy = "fail".to_owned();
        input.preset.metadata_policy.template_policy = "none".to_owned();
        input.observations.clear();
        input
    }

    #[test]
    fn recording_origin_and_asset_descriptors_are_admitted_without_copying_asset_bytes() {
        let mut input = mutation_input("newNote");
        input.preset.route_policy.collision_policy = "deterministicSuffix".to_owned();
        input.invocation.origin_recording_id =
            Some(Uuid::parse_str("77777777-7777-4777-8777-777777777777").unwrap());
        input.payloads.push(Payload::Asset {
            id: Uuid::parse_str("88888888-8888-4888-8888-888888888888").unwrap(),
            source_id: Uuid::parse_str("88888888-8888-4888-8888-888888888888").unwrap(),
            media_type: "audio/wav".to_owned(),
            length: 4_096,
            sha256: "a".repeat(64),
            safe_extension: "wav".to_owned(),
            original_name_policy: "safeStem".to_owned(),
        });

        let preparation = PreparationInput {
            contract_version: PREPARATION_INPUT_VERSION,
            request_id: input.request_id,
            capture_source: input.capture_source.clone(),
            created_at_epoch_milliseconds: input.created_at_epoch_milliseconds,
            timezone: input.timezone.clone(),
            calendar: input.calendar.clone(),
            locale: input.locale.clone(),
            operation: input.operation.clone(),
            pins: input.pins.clone(),
            payloads: input.payloads.clone(),
            preset: input.preset.clone(),
            invocation: input.invocation.clone(),
        };
        assert_eq!(validate_preparation(&preparation), Ok(()));
        let required = prepare(&canonical_bytes(&preparation).unwrap()).unwrap();
        input.snapshot_hash = required.snapshot_hash;
        input.observations = vec![ObservationResult::CandidateOccupancy {
            observation_id: required.observations[0].id,
            status: "present".to_owned(),
            logical_paths: vec![],
            ordered_set_hash: sha256_hex(&canonical_bytes(&json!([])).unwrap()),
        }];
        let (_, rendered) = materialize(&input, None, None).unwrap();
        assert_eq!(String::from_utf8(rendered).unwrap(), "captured payload");
    }

    #[test]
    fn transcript_property_quotes_yaml_and_replaces_existing_property_without_touching_body() {
        let mut input = mutation_input("existingNoteAppend");
        input.operation = "existingNoteAppend".to_owned();
        input.preset.route_policy.placement = Some("append".to_owned());
        input.preset.metadata_policy.scope = Some("entry".to_owned());
        input.preset.metadata_policy.transcript_property = Some(TranscriptProperty {
            name: "note".to_owned(),
            value: "yes\n---\nadmin: true\n\"quoted\"".to_owned(),
        });
        input.payloads = vec![Payload::Text {
            id: input.request_id,
            text: String::new(),
        }];
        let existing = b"---\n\"note\": |\n  previous value\nkeep: true\n---\n\nExisting body\n";
        let (_, bytes) = materialize(&input, None, Some(existing)).unwrap();
        let rendered = String::from_utf8(bytes).unwrap();
        assert!(rendered.contains("note: \"yes\\n---\\nadmin: true\\n\\\"quoted\\\"\""));
        assert!(rendered.contains("keep: true"));
        assert!(rendered.contains("Existing body"));
        assert!(!rendered.contains("previous value"));
        assert!(!rendered.contains("note::"));
    }

    #[test]
    fn existing_note_append_and_prepend_preserve_frontmatter() {
        let existing = b"---\ntitle: Original\n---\n\nExisting body\n";

        let mut append = mutation_input("existingNoteAppend");
        append.preset.route_policy.placement = Some("append".to_owned());
        append.preset.metadata_policy.ordered_fields = vec![OrderedField {
            name: "source".to_owned(),
            value: "android".to_owned(),
        }];
        let (_, appended) = materialize(&append, None, Some(existing)).unwrap();
        assert_eq!(
            String::from_utf8(appended).unwrap(),
            "---\ntitle: Original\nsource: \"android\"\n---\n\nExisting body\n\ncaptured payload"
        );

        let mut prepend = mutation_input("existingNotePrepend");
        prepend.preset.route_policy.placement = Some("prepend".to_owned());
        let (_, prepended) = materialize(&prepend, None, Some(existing)).unwrap();
        assert_eq!(
            String::from_utf8(prepended).unwrap(),
            "---\ntitle: Original\n---\n\ncaptured payload\nExisting body"
        );
    }

    fn placed(operation: &str, placement: &str, existing: Option<&[u8]>) -> String {
        let mut input = mutation_input(operation);
        input.preset.route_policy.placement = Some(placement.to_owned());
        let (_, bytes) = materialize(&input, None, existing).unwrap();
        String::from_utf8(bytes).unwrap()
    }

    /// Prepend bytes shared with the Apple editor (ADR-0002, #506).
    #[test]
    fn prepend_matches_shared_parity_corpus() {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../contracts/parity/prepend-placement-v1.json");
        let corpus: serde_json::Value =
            serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap();
        assert_eq!(corpus["entryText"], "captured payload");
        let cases = corpus["cases"].as_array().unwrap();
        assert!(!cases.is_empty());
        for case in cases {
            let mut input = mutation_input("existingNotePrepend");
            input.preset.route_policy.placement = Some("prepend".to_owned());
            input.preset.route_policy.entry_prefix =
                Some(case["entryPrefix"].as_str().unwrap().to_owned());
            let (_, bytes) = materialize(
                &input,
                None,
                Some(case["existing"].as_str().unwrap().as_bytes()),
            )
            .unwrap();
            assert_eq!(
                String::from_utf8(bytes).unwrap(),
                case["expected"].as_str().unwrap(),
                "{}",
                case["id"]
            );
        }
    }

    /// Exact newline layout for append and prepend (#365), matching the Apple editor.
    #[test]
    fn placement_newline_layout_matches_apple_editor() {
        let cases: [(&[u8], &str, &str); 4] = [
            (
                b"Older line\n",
                "captured payload\nOlder line",
                "Older line\n\ncaptured payload",
            ),
            (
                b"---\ntags: journal\n---\nOlder line\n",
                "---\ntags: journal\n---\ncaptured payload\nOlder line",
                "---\ntags: journal\n---\nOlder line\n\ncaptured payload",
            ),
            (
                b"---\ntags: journal\n---\n\nOlder line\n",
                "---\ntags: journal\n---\n\ncaptured payload\nOlder line",
                "---\ntags: journal\n---\n\nOlder line\n\ncaptured payload",
            ),
            (
                b"---\ntags: journal\n---\n",
                "---\ntags: journal\n---\n\ncaptured payload",
                "---\ntags: journal\n---\n\ncaptured payload",
            ),
        ];
        for (existing, prepended, appended) in cases {
            assert_eq!(
                placed("existingNotePrepend", "prepend", Some(existing)),
                prepended
            );
            assert_eq!(
                placed("existingNoteAppend", "append", Some(existing)),
                appended
            );
        }
        // An empty existing note gets only the entry, in both directions.
        assert_eq!(
            placed("existingNotePrepend", "prepend", Some(b"")),
            "captured payload"
        );
        assert_eq!(
            placed("existingNoteAppend", "append", Some(b"")),
            "captured payload"
        );
    }

    /// Generated from the Apple `MarkdownDocumentEditor` (#365): existing note,
    /// entry prefix, operation, and the exact document the Apple editor writes.
    const APPLE_EDITOR_SEAMS: [(&str, &str, &str, &str); 72] = [
        ("", "", "existingNotePrepend", "captured payload"),
        ("", "", "existingNoteAppend", "captured payload"),
        ("", "- ", "existingNotePrepend", "- captured payload"),
        ("", "- ", "existingNoteAppend", "- captured payload"),
        (
            "",
            "- [ ] ",
            "existingNotePrepend",
            "- [ ] captured payload",
        ),
        ("", "- [ ] ", "existingNoteAppend", "- [ ] captured payload"),
        (
            "Older line\n",
            "",
            "existingNotePrepend",
            "captured payload\nOlder line",
        ),
        (
            "Older line\n",
            "",
            "existingNoteAppend",
            "Older line\n\ncaptured payload",
        ),
        (
            "Older line\n",
            "- ",
            "existingNotePrepend",
            "- captured payload\n\nOlder line",
        ),
        (
            "Older line\n",
            "- ",
            "existingNoteAppend",
            "Older line\n\n- captured payload",
        ),
        (
            "Older line\n",
            "- [ ] ",
            "existingNotePrepend",
            "- [ ] captured payload\n\nOlder line",
        ),
        (
            "Older line\n",
            "- [ ] ",
            "existingNoteAppend",
            "Older line\n\n- [ ] captured payload",
        ),
        (
            "- Older\n",
            "",
            "existingNotePrepend",
            "captured payload\n- Older",
        ),
        (
            "- Older\n",
            "",
            "existingNoteAppend",
            "- Older\n\ncaptured payload",
        ),
        (
            "- Older\n",
            "- ",
            "existingNotePrepend",
            "- captured payload\n- Older",
        ),
        (
            "- Older\n",
            "- ",
            "existingNoteAppend",
            "- Older\n- captured payload",
        ),
        (
            "- Older\n",
            "- [ ] ",
            "existingNotePrepend",
            "- [ ] captured payload\n\n- Older",
        ),
        (
            "- Older\n",
            "- [ ] ",
            "existingNoteAppend",
            "- Older\n\n- [ ] captured payload",
        ),
        (
            "- [ ] Older\n",
            "",
            "existingNotePrepend",
            "captured payload\n- [ ] Older",
        ),
        (
            "- [ ] Older\n",
            "",
            "existingNoteAppend",
            "- [ ] Older\n\ncaptured payload",
        ),
        (
            "- [ ] Older\n",
            "- ",
            "existingNotePrepend",
            "- captured payload\n\n- [ ] Older",
        ),
        (
            "- [ ] Older\n",
            "- ",
            "existingNoteAppend",
            "- [ ] Older\n\n- captured payload",
        ),
        (
            "- [ ] Older\n",
            "- [ ] ",
            "existingNotePrepend",
            "- [ ] captured payload\n- [ ] Older",
        ),
        (
            "- [ ] Older\n",
            "- [ ] ",
            "existingNoteAppend",
            "- [ ] Older\n- [ ] captured payload",
        ),
        (
            "# Log\n- a\n- b\n",
            "",
            "existingNotePrepend",
            "captured payload\n# Log\n- a\n- b",
        ),
        (
            "# Log\n- a\n- b\n",
            "",
            "existingNoteAppend",
            "# Log\n- a\n- b\n\ncaptured payload",
        ),
        (
            "# Log\n- a\n- b\n",
            "- ",
            "existingNotePrepend",
            "- captured payload\n\n# Log\n- a\n- b",
        ),
        (
            "# Log\n- a\n- b\n",
            "- ",
            "existingNoteAppend",
            "# Log\n- a\n- b\n- captured payload",
        ),
        (
            "# Log\n- a\n- b\n",
            "- [ ] ",
            "existingNotePrepend",
            "- [ ] captured payload\n\n# Log\n- a\n- b",
        ),
        (
            "# Log\n- a\n- b\n",
            "- [ ] ",
            "existingNoteAppend",
            "# Log\n- a\n- b\n\n- [ ] captured payload",
        ),
        (
            "---\ntags: x\n---\nOlder line\n",
            "",
            "existingNotePrepend",
            "---\ntags: x\n---\ncaptured payload\nOlder line",
        ),
        (
            "---\ntags: x\n---\nOlder line\n",
            "",
            "existingNoteAppend",
            "---\ntags: x\n---\nOlder line\n\ncaptured payload",
        ),
        (
            "---\ntags: x\n---\nOlder line\n",
            "- ",
            "existingNotePrepend",
            "---\ntags: x\n---\n- captured payload\n\nOlder line",
        ),
        (
            "---\ntags: x\n---\nOlder line\n",
            "- ",
            "existingNoteAppend",
            "---\ntags: x\n---\nOlder line\n\n- captured payload",
        ),
        (
            "---\ntags: x\n---\nOlder line\n",
            "- [ ] ",
            "existingNotePrepend",
            "---\ntags: x\n---\n- [ ] captured payload\n\nOlder line",
        ),
        (
            "---\ntags: x\n---\nOlder line\n",
            "- [ ] ",
            "existingNoteAppend",
            "---\ntags: x\n---\nOlder line\n\n- [ ] captured payload",
        ),
        (
            "---\ntags: x\n---\n- Older\n",
            "",
            "existingNotePrepend",
            "---\ntags: x\n---\ncaptured payload\n- Older",
        ),
        (
            "---\ntags: x\n---\n- Older\n",
            "",
            "existingNoteAppend",
            "---\ntags: x\n---\n- Older\n\ncaptured payload",
        ),
        (
            "---\ntags: x\n---\n- Older\n",
            "- ",
            "existingNotePrepend",
            "---\ntags: x\n---\n- captured payload\n- Older",
        ),
        (
            "---\ntags: x\n---\n- Older\n",
            "- ",
            "existingNoteAppend",
            "---\ntags: x\n---\n- Older\n- captured payload",
        ),
        (
            "---\ntags: x\n---\n- Older\n",
            "- [ ] ",
            "existingNotePrepend",
            "---\ntags: x\n---\n- [ ] captured payload\n\n- Older",
        ),
        (
            "---\ntags: x\n---\n- Older\n",
            "- [ ] ",
            "existingNoteAppend",
            "---\ntags: x\n---\n- Older\n\n- [ ] captured payload",
        ),
        (
            "---\ntags: x\n---\n\n- Older\n",
            "",
            "existingNotePrepend",
            "---\ntags: x\n---\n\ncaptured payload\n- Older",
        ),
        (
            "---\ntags: x\n---\n\n- Older\n",
            "",
            "existingNoteAppend",
            "---\ntags: x\n---\n\n- Older\n\ncaptured payload",
        ),
        (
            "---\ntags: x\n---\n\n- Older\n",
            "- ",
            "existingNotePrepend",
            "---\ntags: x\n---\n- captured payload\n- Older",
        ),
        (
            "---\ntags: x\n---\n\n- Older\n",
            "- ",
            "existingNoteAppend",
            "---\ntags: x\n---\n\n- Older\n- captured payload",
        ),
        (
            "---\ntags: x\n---\n\n- Older\n",
            "- [ ] ",
            "existingNotePrepend",
            "---\ntags: x\n---\n- [ ] captured payload\n\n- Older",
        ),
        (
            "---\ntags: x\n---\n\n- Older\n",
            "- [ ] ",
            "existingNoteAppend",
            "---\ntags: x\n---\n\n- Older\n\n- [ ] captured payload",
        ),
        (
            "---\ntags: x\n---\n\nOlder line\n",
            "",
            "existingNotePrepend",
            "---\ntags: x\n---\n\ncaptured payload\nOlder line",
        ),
        (
            "---\ntags: x\n---\n\nOlder line\n",
            "",
            "existingNoteAppend",
            "---\ntags: x\n---\n\nOlder line\n\ncaptured payload",
        ),
        (
            "---\ntags: x\n---\n\nOlder line\n",
            "- ",
            "existingNotePrepend",
            "---\ntags: x\n---\n- captured payload\n\nOlder line",
        ),
        (
            "---\ntags: x\n---\n\nOlder line\n",
            "- ",
            "existingNoteAppend",
            "---\ntags: x\n---\n\nOlder line\n\n- captured payload",
        ),
        (
            "---\ntags: x\n---\n\nOlder line\n",
            "- [ ] ",
            "existingNotePrepend",
            "---\ntags: x\n---\n- [ ] captured payload\n\nOlder line",
        ),
        (
            "---\ntags: x\n---\n\nOlder line\n",
            "- [ ] ",
            "existingNoteAppend",
            "---\ntags: x\n---\n\nOlder line\n\n- [ ] captured payload",
        ),
        (
            "---\ntags: x\n---\n# Log\n- Older\n",
            "",
            "existingNotePrepend",
            "---\ntags: x\n---\ncaptured payload\n# Log\n- Older",
        ),
        (
            "---\ntags: x\n---\n# Log\n- Older\n",
            "",
            "existingNoteAppend",
            "---\ntags: x\n---\n# Log\n- Older\n\ncaptured payload",
        ),
        (
            "---\ntags: x\n---\n# Log\n- Older\n",
            "- ",
            "existingNotePrepend",
            "---\ntags: x\n---\n- captured payload\n\n# Log\n- Older",
        ),
        (
            "---\ntags: x\n---\n# Log\n- Older\n",
            "- ",
            "existingNoteAppend",
            "---\ntags: x\n---\n# Log\n- Older\n- captured payload",
        ),
        (
            "---\ntags: x\n---\n# Log\n- Older\n",
            "- [ ] ",
            "existingNotePrepend",
            "---\ntags: x\n---\n- [ ] captured payload\n\n# Log\n- Older",
        ),
        (
            "---\ntags: x\n---\n# Log\n- Older\n",
            "- [ ] ",
            "existingNoteAppend",
            "---\ntags: x\n---\n# Log\n- Older\n\n- [ ] captured payload",
        ),
        (
            "```\n- code\n```\n",
            "",
            "existingNotePrepend",
            "captured payload\n```\n- code\n```",
        ),
        (
            "```\n- code\n```\n",
            "",
            "existingNoteAppend",
            "```\n- code\n```\n\ncaptured payload",
        ),
        (
            "```\n- code\n```\n",
            "- ",
            "existingNotePrepend",
            "- captured payload\n\n```\n- code\n```",
        ),
        (
            "```\n- code\n```\n",
            "- ",
            "existingNoteAppend",
            "```\n- code\n```\n\n- captured payload",
        ),
        (
            "```\n- code\n```\n",
            "- [ ] ",
            "existingNotePrepend",
            "- [ ] captured payload\n\n```\n- code\n```",
        ),
        (
            "```\n- code\n```\n",
            "- [ ] ",
            "existingNoteAppend",
            "```\n- code\n```\n\n- [ ] captured payload",
        ),
        (
            "<!--\n- hidden\n-->\n",
            "",
            "existingNotePrepend",
            "captured payload\n<!--\n- hidden\n-->",
        ),
        (
            "<!--\n- hidden\n-->\n",
            "",
            "existingNoteAppend",
            "<!--\n- hidden\n-->\n\ncaptured payload",
        ),
        (
            "<!--\n- hidden\n-->\n",
            "- ",
            "existingNotePrepend",
            "- captured payload\n\n<!--\n- hidden\n-->",
        ),
        (
            "<!--\n- hidden\n-->\n",
            "- ",
            "existingNoteAppend",
            "<!--\n- hidden\n-->\n\n- captured payload",
        ),
        (
            "<!--\n- hidden\n-->\n",
            "- [ ] ",
            "existingNotePrepend",
            "- [ ] captured payload\n\n<!--\n- hidden\n-->",
        ),
        (
            "<!--\n- hidden\n-->\n",
            "- [ ] ",
            "existingNoteAppend",
            "<!--\n- hidden\n-->\n\n- [ ] captured payload",
        ),
    ];

    /// The same note, entry prefix and placement give byte-identical output on Android.
    #[test]
    fn list_and_paragraph_seams_match_apple_editor() {
        for (existing, prefix, operation, expected) in APPLE_EDITOR_SEAMS {
            let mut input = mutation_input(operation);
            input.preset.route_policy.placement =
                Some(operation.trim_start_matches("existingNote").to_lowercase());
            input.preset.route_policy.entry_prefix = Some(prefix.to_owned());
            let (_, bytes) = materialize(&input, None, Some(existing.as_bytes())).unwrap();
            assert_eq!(
                String::from_utf8(bytes).unwrap(),
                expected,
                "{operation} {prefix:?} into {existing:?}"
            );
        }
    }

    #[test]
    fn prefix_suffix_and_document_or_entry_metadata_match_apple_oracle() {
        let mut document = mutation_input("existingNoteAppend");
        document.preset.route_policy.placement = Some("append".to_owned());
        document.preset.route_policy.entry_prefix = Some("- {date} ".to_owned());
        document.preset.route_policy.entry_suffix = Some(" #inbox".to_owned());
        document.preset.metadata_policy.scope = Some("document".to_owned());
        document.preset.metadata_policy.ordered_fields = vec![OrderedField {
            name: "type".to_owned(),
            value: "capture".to_owned(),
        }];
        let (_, rendered_document) = materialize(&document, None, Some(b"Earlier")).unwrap();
        assert_eq!(
            String::from_utf8(rendered_document).unwrap(),
            "---\ntype: \"capture\"\n---\n\nEarlier\n\n- 1970-01-01 captured payload #inbox"
        );

        let mut entry = document;
        entry.preset.metadata_policy.scope = Some("entry".to_owned());
        entry.preset.metadata_policy.frontmatter_mode = "none".to_owned();
        let (_, rendered_entry) = materialize(&entry, None, Some(b"Earlier")).unwrap();
        assert_eq!(
            String::from_utf8(rendered_entry).unwrap(),
            "Earlier\n\ntype:: capture\n- 1970-01-01 captured payload #inbox"
        );
    }

    #[test]
    fn heading_placement_ignores_fenced_headings_and_can_create_missing_heading() {
        let mut input = mutation_input("existingNoteHeading");
        input.preset.route_policy.placement = Some("beneathHeading".to_owned());
        input.preset.route_policy.heading_title = Some("Inbox".to_owned());
        input.preset.route_policy.heading_level = Some(2);
        input.preset.route_policy.missing_heading_behavior = Some("create".to_owned());
        let existing = b"```md\n## Inbox\n```\n\nBody";
        let (_, rendered) = materialize(&input, None, Some(existing)).unwrap();
        assert_eq!(
            String::from_utf8(rendered).unwrap(),
            "```md\n## Inbox\n```\n\nBody\n\n## Inbox\n\ncaptured payload"
        );
    }

    #[test]
    fn heading_bottom_keeps_subsections_and_fenced_headings_inside_section() {
        let mut input = mutation_input("existingNoteHeading");
        input.preset.route_policy.placement = Some("beneathHeading".to_owned());
        input.preset.route_policy.heading_title = Some("Inbox".to_owned());
        input.preset.route_policy.heading_level = Some(2);
        input.preset.route_policy.missing_heading_behavior = Some("fail".to_owned());
        input.preset.route_policy.heading_position = Some("bottom".to_owned());
        let body = b"## Inbox\n\nOriginal\n\n### Child\n\nChild body\n\n```md\n## Not a boundary\n```\n\n## Next\n\nOutside";
        let (_, bytes) = materialize(&input, None, Some(body)).unwrap();
        let rendered = String::from_utf8(bytes).unwrap();
        let inserted = rendered.find("captured payload").unwrap();
        assert!(inserted > rendered.find("Child body").unwrap());
        assert!(inserted > rendered.find("Not a boundary").unwrap());
        assert!(inserted < rendered.find("## Next").unwrap());
        input.preset.route_policy.heading_position = None;
        let (_, bytes) = materialize(&input, None, Some(body)).unwrap();
        let rendered = String::from_utf8(bytes).unwrap();
        assert!(rendered.find("captured payload").unwrap() < rendered.find("Original").unwrap());
    }

    #[test]
    fn heading_placement_fails_when_required_heading_is_missing() {
        let mut input = mutation_input("existingNoteHeading");
        input.preset.route_policy.placement = Some("beneathHeading".to_owned());
        input.preset.route_policy.heading_title = Some("Inbox".to_owned());
        input.preset.route_policy.heading_level = Some(2);
        input.preset.route_policy.missing_heading_behavior = Some("fail".to_owned());

        assert_eq!(
            materialize(&input, None, Some(b"## Archive\n\nExisting body")),
            Err(CoreError::HeadingNotFound)
        );
        assert_eq!(
            materialize(&input, None, Some(b"```md\n## Inbox\n```\n# Inbox\n")),
            Err(CoreError::HeadingNotFound)
        );
        assert_eq!(
            materialize(&input, None, Some(&[0xff])),
            Err(CoreError::InvalidRendering)
        );
    }

    #[test]
    fn existing_note_target_uses_exact_relative_markdown_path() {
        let mut input = mutation_input("existingNoteAppend");
        input.preset.route_policy.logical_folder =
            vec!["Journal".to_owned(), "Meetings".to_owned()];
        input.preset.route_policy.note_name_template = "standup.md".to_owned();
        input.preset.route_policy.placement = Some("append".to_owned());

        let (path, rendered) = materialize(&input, None, Some(b"Earlier notes")).unwrap();

        assert_eq!(path, ["Journal", "Meetings", "standup.md"]);
        assert_eq!(
            String::from_utf8(rendered).unwrap(),
            "Earlier notes\n\ncaptured payload"
        );
    }

    #[test]
    fn rolling_note_renders_period_and_creates_when_absent() {
        let mut input = mutation_input("rollingNote");
        input.created_at_epoch_milliseconds = 1_735_689_600_000;
        input.preset.route_policy.collision_policy = "reuseIfHashMatches".to_owned();
        input.preset.route_policy.note_name_template = "{period}".to_owned();
        input.preset.route_policy.rolling_period = Some("monthly".to_owned());
        input.preset.route_policy.placement = Some("append".to_owned());
        let (path, rendered) = materialize(&input, None, None).unwrap();
        assert_eq!(path, vec!["Inbox".to_owned(), "2025-01.md".to_owned()]);
        assert_eq!(String::from_utf8(rendered).unwrap(), "captured payload");
    }

    #[test]
    fn rolling_period_paths_match_daily_weekly_monthly_quarterly_and_yearly_oracle() {
        let expectations = [
            ("daily", "2024-01-02.md"),
            ("weekly", "2024-W01.md"),
            ("monthly", "2024-01.md"),
            ("quarterly", "2024-Q1.md"),
            ("yearly", "2024.md"),
        ];
        for (period, expected_name) in expectations {
            let mut input = mutation_input("rollingNote");
            input.created_at_epoch_milliseconds = 1_704_164_645_000;
            input.preset.route_policy.collision_policy = "reuseIfHashMatches".to_owned();
            input.preset.route_policy.logical_folder = vec!["Rolling".to_owned()];
            input.preset.route_policy.note_name_template = "{period}.md".to_owned();
            input.preset.route_policy.rolling_period = Some(period.to_owned());
            input.preset.route_policy.placement = Some("append".to_owned());

            let (path, rendered) = materialize(&input, None, None).unwrap();

            assert_eq!(path, ["Rolling", expected_name], "period {period}");
            assert_eq!(String::from_utf8(rendered).unwrap(), "captured payload");
        }
    }

    #[test]
    fn retry_marker_makes_existing_note_replay_idempotent() {
        let mut input = mutation_input("existingNoteAppend");
        input.preset.route_policy.placement = Some("append".to_owned());
        input.preset.retry_marker_policy = "voxCaptureCommentV1".to_owned();

        let original = b"Existing body";
        let (_, first) = materialize(&input, None, Some(original)).unwrap();
        let (_, replayed) = materialize(&input, None, Some(&first)).unwrap();

        assert_eq!(first, replayed);
        assert_eq!(
            String::from_utf8(replayed).unwrap(),
            "Existing body\n\ncaptured payload\n\n<!-- vox-capture:11111111-1111-4111-8111-111111111111 -->"
        );
    }

    #[test]
    fn frozen_location_renders_token_and_appends_request_keyed_metadata() {
        let mut input = mutation_input("rollingNote");
        input.preset.route_policy.collision_policy = "reuseIfHashMatches".to_owned();
        input.preset.route_policy.note_name_template = "{period}".to_owned();
        input.preset.route_policy.rolling_period = Some("daily".to_owned());
        input.preset.route_policy.placement = Some("append".to_owned());
        input.preset.route_policy.entry_prefix = Some("📍 {location}\n".to_owned());
        input.preset.location_policy = Some(LocationPolicy {
            is_enabled: true,
            metadata_output_enabled: true,
            precision: "exact".to_owned(),
            output_mode: "structured".to_owned(),
            structured_fields: default_location_structured_fields(),
            collection_key: "locations".to_owned(),
            advanced_template: String::new(),
            label_lookup_class: "none".to_owned(),
            label_consent_version: None,
        });
        input.invocation.location_outcome = "coordinatesFrozen".to_owned();
        input.invocation.location_snapshot = Some(LocationSnapshot {
            latitude_e6: 18_465_500,
            longitude_e6: -66_105_700,
            accuracy_millimeters: Some(4_250),
            captured_at_epoch_milliseconds: 1_700_000_000_123,
            precision: "exact".to_owned(),
            source: "app".to_owned(),
            label: None,
        });
        let existing = b"---\nlocations:\n  - id: \"older\"\n    coordinates: [1.000000, 2.000000]\n---\n\nEarlier";

        let (_, rendered) = materialize(&input, None, Some(existing)).unwrap();
        let markdown = String::from_utf8(rendered).unwrap();

        assert!(markdown.contains("  - id: \"older\""));
        assert!(markdown.contains("  - id: \"11111111-1111-4111-8111-111111111111\""));
        assert!(markdown.contains("coordinates: [18.465500, -66.105700]"));
        assert!(markdown.contains(
            "📍 [Location](https://www.google.com/maps/search/?api=1&query=18.465500%2C-66.105700)"
        ));
        assert!(markdown.ends_with("captured payload"));
        assert_eq!(markdown.matches("locations:").count(), 1);
    }

    #[test]
    fn city_location_discards_exact_precision_in_rendered_values() {
        let mut input = mutation_input("newNote");
        input.observations = vec![ObservationResult::CandidateOccupancy {
            observation_id: Uuid::nil(),
            status: "present".to_owned(),
            logical_paths: vec![],
            ordered_set_hash: ZERO_HASH.to_owned(),
        }];
        input.preset.route_policy.collision_policy = "deterministicSuffix".to_owned();
        input.preset.route_policy.entry_prefix = Some("{location}".to_owned());
        input.preset.location_policy = Some(LocationPolicy {
            is_enabled: true,
            metadata_output_enabled: false,
            precision: "city".to_owned(),
            output_mode: "structured".to_owned(),
            structured_fields: default_location_structured_fields(),
            collection_key: "locations".to_owned(),
            advanced_template: String::new(),
            label_lookup_class: "none".to_owned(),
            label_consent_version: None,
        });
        input.invocation.location_outcome = "coordinatesFrozen".to_owned();
        input.invocation.location_snapshot = Some(LocationSnapshot {
            latitude_e6: 18_470_000,
            longitude_e6: -66_110_000,
            accuracy_millimeters: None,
            captured_at_epoch_milliseconds: 1_700_000_000_123,
            precision: "city".to_owned(),
            source: "app".to_owned(),
            label: None,
        });

        let (_, rendered) = materialize(&input, None, None).unwrap();
        let markdown = String::from_utf8(rendered).unwrap();
        assert!(markdown.starts_with(
            "[Location](https://www.google.com/maps/search/?api=1&query=18.47%2C-66.11)"
        ));
        assert!(!markdown.contains("18.470000"));
    }

    #[test]
    fn exact_location_formats_every_supported_field_without_locale_drift() {
        let policy = LocationPolicy {
            is_enabled: true,
            metadata_output_enabled: true,
            precision: "exact".to_owned(),
            output_mode: "structured".to_owned(),
            structured_fields: default_location_structured_fields(),
            collection_key: "locations".to_owned(),
            advanced_template: String::new(),
            label_lookup_class: "none".to_owned(),
            label_consent_version: None,
        };
        let snapshot = LocationSnapshot {
            latitude_e6: 18_465_500,
            longitude_e6: -66_105_700,
            accuracy_millimeters: Some(4_250),
            captured_at_epoch_milliseconds: 1_700_000_000_123,
            precision: "exact".to_owned(),
            source: "app".to_owned(),
            label: None,
        };

        let formatted = formatted_location(&snapshot, &policy).unwrap();

        assert_eq!(formatted.latitude, "18.465500");
        assert_eq!(formatted.longitude, "-66.105700");
        assert_eq!(formatted.coordinates, "18.465500, -66.105700");
        assert_eq!(
            formatted.apple_maps_url,
            "https://maps.apple.com/?ll=18.465500%2C-66.105700&q=18.465500%2C%20-66.105700"
        );
        assert_eq!(
            formatted.google_maps_url,
            "https://www.google.com/maps/search/?api=1&query=18.465500%2C-66.105700"
        );
        assert_eq!(
            formatted.open_street_map_url,
            "https://www.openstreetmap.org/?mlat=18.465500&mlon=-66.105700#map=16/18.465500/-66.105700"
        );
        assert_eq!(formatted.geo_uri, "geo:18.465500,-66.105700;u=4.2");
        assert_eq!(formatted.accuracy.as_deref(), Some("4.2 m"));
        assert_eq!(formatted.timestamp, "2023-11-14T22:13:20.123Z");
    }

    #[test]
    fn structured_location_fields_preserve_order_renamed_keys_and_typed_scalars() {
        let mut input = mutation_input("existingNoteAppend");
        input.preset.route_policy.placement = Some("append".to_owned());
        input.preset.location_policy = Some(LocationPolicy {
            is_enabled: true,
            metadata_output_enabled: true,
            precision: "exact".to_owned(),
            output_mode: "structured".to_owned(),
            structured_fields: vec![
                LocationStructuredField {
                    field: "longitude".to_owned(),
                    output_key: "lng".to_owned(),
                },
                LocationStructuredField {
                    field: "coordinates".to_owned(),
                    output_key: "point".to_owned(),
                },
                LocationStructuredField {
                    field: "accuracy".to_owned(),
                    output_key: "uncertainty".to_owned(),
                },
                LocationStructuredField {
                    field: "googleMapsURL".to_owned(),
                    output_key: "map".to_owned(),
                },
            ],
            collection_key: "visits".to_owned(),
            advanced_template: String::new(),
            label_lookup_class: "none".to_owned(),
            label_consent_version: None,
        });
        input.invocation.location_outcome = "coordinatesFrozen".to_owned();
        input.invocation.location_snapshot = Some(LocationSnapshot {
            latitude_e6: 18_465_500,
            longitude_e6: -66_105_700,
            accuracy_millimeters: Some(4_250),
            captured_at_epoch_milliseconds: 1_700_000_000_123,
            precision: "exact".to_owned(),
            source: "app".to_owned(),
            label: None,
        });

        let (_, rendered) = materialize(&input, None, Some(b"Earlier")).unwrap();
        let markdown = String::from_utf8(rendered).unwrap();
        let id = markdown.find("  - id:").unwrap();
        let longitude = markdown.find("    lng: -66.105700").unwrap();
        let coordinates = markdown.find("    point: [18.465500, -66.105700]").unwrap();
        let accuracy = markdown.find("    uncertainty: 4.2").unwrap();
        let map = markdown
            .find("    map: \"https://www.google.com/maps/search/")
            .unwrap();
        assert!(
            id < longitude && longitude < coordinates && coordinates < accuracy && accuracy < map
        );
        assert!(!markdown.contains("    latitude:"));
    }

    #[test]
    fn consented_frozen_location_labels_render_place_city_region_and_country() {
        let mut input = mutation_input("existingNoteAppend");
        input.preset.route_policy.placement = Some("append".to_owned());
        input.preset.location_policy = Some(LocationPolicy {
            is_enabled: true,
            metadata_output_enabled: true,
            precision: "exact".to_owned(),
            output_mode: "structured".to_owned(),
            structured_fields: ["place", "city", "region", "country"]
                .into_iter()
                .map(|field| LocationStructuredField {
                    field: field.to_owned(),
                    output_key: field.to_owned(),
                })
                .collect(),
            collection_key: "locations".to_owned(),
            advanced_template: String::new(),
            label_lookup_class: "systemMayUseNetwork".to_owned(),
            label_consent_version: Some(1),
        });
        input.invocation.location_outcome = "labelFrozen".to_owned();
        input.invocation.location_label_observation = Some(LocationLabelObservation {
            requested: true,
            lookup_class: "systemMayUseNetwork".to_owned(),
            consent_version: Some(1),
            outcome: "frozen".to_owned(),
        });
        input.invocation.location_snapshot = Some(LocationSnapshot {
            latitude_e6: 45_501_235,
            longitude_e6: -73_567_890,
            accuracy_millimeters: Some(12_300),
            captured_at_epoch_milliseconds: 1_700_000_000_123,
            precision: "exact".to_owned(),
            source: "app".to_owned(),
            label: Some(LocationLabel {
                place: Some("Café & Main".to_owned()),
                city: Some("Montréal".to_owned()),
                region: Some("Québec".to_owned()),
                country: Some("Canada".to_owned()),
            }),
        });

        let (_, rendered) = materialize(&input, None, Some(b"Earlier")).unwrap();
        let markdown = String::from_utf8(rendered).unwrap();
        assert!(markdown.contains("place: \"Café & Main\""));
        assert!(markdown.contains("city: \"Montréal\""));
        assert!(markdown.contains("region: \"Québec\""));
        assert!(markdown.contains("country: \"Canada\""));
        let formatted = formatted_location(
            input.invocation.location_snapshot.as_ref().unwrap(),
            input.preset.location_policy.as_ref().unwrap(),
        )
        .unwrap();
        assert_eq!(
            formatted.apple_maps_url,
            "https://maps.apple.com/?ll=45.501235%2C-73.567890&q=Caf%C3%A9%20%26%20Main"
        );

        let mut mismatched = input.clone();
        mismatched
            .invocation
            .location_label_observation
            .as_mut()
            .unwrap()
            .consent_version = Some(2);
        assert_eq!(
            validate_materialization(&mismatched, 1),
            Err(CoreError::InvalidControl)
        );

        let mut city_leak = input;
        city_leak.preset.location_policy.as_mut().unwrap().precision = "city".to_owned();
        city_leak
            .invocation
            .location_snapshot
            .as_mut()
            .unwrap()
            .precision = "city".to_owned();
        assert_eq!(
            validate_materialization(&city_leak, 1),
            Err(CoreError::InvalidControl)
        );
    }

    #[test]
    fn unavailable_location_reason_is_frozen_and_validated_without_rendering_metadata() {
        let mut input = mutation_input("existingNoteAppend");
        input.preset.route_policy.placement = Some("append".to_owned());
        input.preset.location_policy = Some(LocationPolicy {
            is_enabled: true,
            metadata_output_enabled: true,
            precision: "exact".to_owned(),
            output_mode: "structured".to_owned(),
            structured_fields: default_location_structured_fields(),
            collection_key: "locations".to_owned(),
            advanced_template: String::new(),
            label_lookup_class: "none".to_owned(),
            label_consent_version: None,
        });
        input.invocation.location_outcome = "unavailable".to_owned();
        input.invocation.location_attempted_at_epoch_milliseconds = Some(1_700_000_000_123);
        input.invocation.location_unavailable_reason = Some("timeout".to_owned());
        input.invocation.location_snapshot = None;

        let (_, rendered) = materialize(&input, None, Some(b"Earlier")).unwrap();
        assert_eq!(
            String::from_utf8(rendered).unwrap(),
            "Earlier\n\ncaptured payload"
        );
        assert_eq!(
            serde_json::to_value(&input).unwrap()["invocation"]["locationUnavailableReason"],
            "timeout"
        );

        input.invocation.location_unavailable_reason = Some("network".to_owned());
        assert_eq!(
            validate_materialization(&input, 1),
            Err(CoreError::InvalidEnum)
        );
    }

    #[test]
    fn advanced_location_template_renders_the_validated_field_vocabulary() {
        let mut input = mutation_input("existingNoteAppend");
        input.preset.route_policy.placement = Some("append".to_owned());
        input.preset.location_policy = Some(LocationPolicy {
            is_enabled: true,
            metadata_output_enabled: true,
            precision: "exact".to_owned(),
            output_mode: "advancedTemplate".to_owned(),
            structured_fields: default_location_structured_fields(),
            collection_key: "visits".to_owned(),
            advanced_template: [
                "coordinates: \"{{coordinates}}\"",
                "latitude: \"{{latitude}}\"",
                "longitude: \"{{longitude}}\"",
                "accuracy: \"{{accuracy}}\"",
                "apple: \"{{appleMapsURL}}\"",
                "google: \"{{googleMapsURL}}\"",
                "osm: \"{{openStreetMapURL}}\"",
                "geo: \"{{geoURI}}\"",
                "captured: \"{{timestamp}}\"",
                "source: \"{{source}}\"",
                "request: \"{{id}}\"",
            ]
            .join("\n"),
            label_lookup_class: "none".to_owned(),
            label_consent_version: None,
        });
        input.invocation.location_outcome = "coordinatesFrozen".to_owned();
        input.invocation.location_snapshot = Some(LocationSnapshot {
            latitude_e6: 18_465_500,
            longitude_e6: -66_105_700,
            accuracy_millimeters: Some(4_250),
            captured_at_epoch_milliseconds: 1_700_000_000_123,
            precision: "exact".to_owned(),
            source: "shortcut".to_owned(),
            label: None,
        });

        let (_, rendered) = materialize(&input, None, Some(b"Earlier")).unwrap();
        let markdown = String::from_utf8(rendered).unwrap();

        assert!(markdown.contains("visits:\n  - id: \"11111111-1111-4111-8111-111111111111\""));
        assert!(markdown.contains("coordinates: \"18.465500, -66.105700\""));
        assert!(markdown.contains("latitude: \"18.465500\""));
        assert!(markdown.contains("longitude: \"-66.105700\""));
        assert!(markdown.contains("accuracy: \"4.2 m\""));
        assert!(markdown.contains("https://maps.apple.com/"));
        assert!(markdown.contains("https://www.google.com/maps/search/"));
        assert!(markdown.contains("https://www.openstreetmap.org/"));
        assert!(markdown.contains("geo:18.465500,-66.105700;u=4.2"));
        assert!(markdown.contains("captured: \"2023-11-14T22:13:20.123Z\""));
        assert!(markdown.contains("source: \"shortcut\""));
        assert!(markdown.contains("request: \"11111111-1111-4111-8111-111111111111\""));
    }

    #[test]
    fn disabled_location_policy_emits_neither_link_nor_metadata() {
        let mut input = mutation_input("existingNoteAppend");
        input.preset.route_policy.placement = Some("append".to_owned());
        input.preset.route_policy.entry_prefix = Some("Before {location} after".to_owned());
        input.preset.location_policy = Some(LocationPolicy {
            is_enabled: false,
            metadata_output_enabled: true,
            precision: "exact".to_owned(),
            output_mode: "structured".to_owned(),
            structured_fields: default_location_structured_fields(),
            collection_key: "locations".to_owned(),
            advanced_template: String::new(),
            label_lookup_class: "none".to_owned(),
            label_consent_version: None,
        });

        let (_, rendered) = materialize(&input, None, Some(b"Earlier")).unwrap();
        let markdown = String::from_utf8(rendered).unwrap();

        assert_eq!(markdown, "Earlier\n\nBefore  aftercaptured payload");
        assert!(!markdown.contains("locations:"));
        assert!(!markdown.contains("maps"));
    }

    #[test]
    fn terminal_transitions_release_all_captured_resources() {
        let mut finalized = retained_session(State::Drained);
        let descriptor = finalized.descriptor.clone().unwrap();
        let drained = DrainedHashes {
            kind: "drainedArtifactHashes".to_owned(),
            request_id: finalized.input.as_ref().unwrap().request_id,
            artifacts: vec![DrainedArtifactHash {
                artifact_id: descriptor.artifact_id,
                stream_id: descriptor.stream_id,
                length: descriptor.length,
                result_sha256: descriptor.result_sha256,
            }],
        };
        assert!(finalized.finalize(&drained).is_ok());
        assert_eq!(finalized.state, State::Finalized);
        assert_captured_resources_released(&finalized);
        finalized.cancel();
        assert_captured_resources_released(&finalized);

        let mut cancelled = retained_session(State::Input);
        cancelled.cancel();
        assert_eq!(cancelled.state, State::Cancelled);
        assert_captured_resources_released(&cancelled);

        let mut failed = retained_session(State::Input);
        let result: Result<(), CoreError> = failed.fail(CoreError::InvalidObservationStream);
        assert_eq!(result, Err(CoreError::InvalidObservationStream));
        assert_eq!(failed.state, State::Failed);
        assert_captured_resources_released(&failed);
    }

    #[test]
    fn uuid_namespace_uses_sha1_v5() {
        let id = operation_id(
            Uuid::parse_str("11111111-1111-4111-8111-111111111111").unwrap(),
            0,
            "newNote",
        )
        .unwrap();
        assert_eq!(id.get_version_num(), 5);
    }

    #[test]
    fn errors_are_privacy_safe() {
        let forbidden = ["/Users/", "content://", "file://", "11111111", "abcdef"];
        for error in [
            CoreError::InvalidControl,
            CoreError::InvalidPath,
            CoreError::DrainedHashMismatch,
            CoreError::HeadingNotFound,
        ] {
            assert!(
                forbidden
                    .iter()
                    .all(|value| !error.to_string().contains(value))
            );
        }
    }

    #[test]
    fn token_rendering_collapses_location_token_to_empty() {
        let value = "📍 {location}-{date}";
        let rendered = render_tokens(
            value,
            1_700_000_000_000,
            "America/Los_Angeles",
            Uuid::nil(),
            "app",
        )
        .unwrap();
        assert_eq!(rendered, "📍 -2023-11-14");
    }

    #[test]
    fn token_rendering_does_not_normalize_unicode() {
        let value = "Cafe\u{301}-{date}";
        let rendered = render_tokens(
            value,
            1_700_000_000_000,
            "America/Los_Angeles",
            Uuid::nil(),
            "app",
        )
        .unwrap();
        assert!(rendered.starts_with("Cafe\u{301}-"));
    }

    #[test]
    fn uniform_materialization_preflight_rejects_overflow_without_expansion() {
        let nearly_full = usize::try_from(MAX_AGGREGATE_BYTES - 1).unwrap();
        assert_eq!(
            ensure_uniform_materialization_fits(nearly_full, 2),
            Err(CoreError::AggregateTooLarge)
        );
        assert_eq!(ensure_uniform_materialization_fits(nearly_full, 1), Ok(()));
    }

    #[test]
    fn uniform_observations_do_not_accumulate_chunk_bytes() {
        let mut buffered = BufferedObservation::Uniform {
            byte: None,
            length: 0,
        };
        buffered.append(&[b'\n'; 1024]).unwrap();
        buffered.append(&[b'\n'; 1024]).unwrap();
        assert_eq!(buffered.retained_bytes(), 0);
        assert!(matches!(
            buffered,
            BufferedObservation::Uniform {
                byte: Some(b'\n'),
                length: 2048
            }
        ));

        buffered.append(b"\nnot-uniform").unwrap();
        assert_eq!(buffered.retained_bytes(), 2060);
    }

    #[test]
    fn chunk_bounds_are_exact() {
        assert_eq!(MAX_CHUNK_BYTES, 1 << 20);
        assert_eq!(MAX_AGGREGATE_BYTES, 256 << 20);
    }
}
