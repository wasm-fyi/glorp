pub(all) enum HttpMethod {
  Get
  Post
  Put
  Patch
  Delete
} derive(Eq)

pub fn HttpMethod::to_bit(self : HttpMethod) -> Int {
  match self {
    Get => 1
    Post => 2
    Put => 4
    Patch => 8
    Delete => 16
  }
}

pub(all) enum ParamLocation {
  Path
  Query
  Header
  Cookie
} derive(Eq)

pub(all) enum ParamStyle {
  Simple
  Form
  Label
  Matrix
  PipeDelimited
  SpaceDelimited
  DeepObject
} derive(Eq)

pub(all) enum SchemaFormat {
  FmtNone
  FmtUuid
  FmtEmail
  FmtDateTime
  FmtDate
  FmtIpv4
  FmtUri
  FmtHostname
} derive(Eq)

// Type bitmasks for OpenAPI 3.1 / JSON Schema 2020-12 union types (e.g. ["string", "null"])
pub let ty_any : Int = 0
pub let ty_null : Int = 1
pub let ty_bool : Int = 2
pub let ty_int : Int = 4
pub let ty_number : Int = 8
pub let ty_string : Int = 16
pub let ty_array : Int = 32
pub let ty_object : Int = 64

pub(all) struct PropSchema {
  name : String
  schema : Schema
}

pub(all) struct DiscriminatorEntry {
  tag : String
  ref_name : String
}

pub(all) struct Schema {
  ref_name : String
  type_mask : Int
  nullable : Bool
  min_len : Int
  max_len : Int
  format : SchemaFormat
  enum_strs : Array[String]
  const_str : String
  has_min : Bool
  minimum : Double
  has_max : Bool
  maximum : Double
  excl_min : Bool
  excl_max : Bool
  multiple_of : Double
  min_items : Int
  max_items : Int
  unique_items : Bool
  items : Schema?
  prefix_items : Array[Schema]
  properties : Array[PropSchema]
  required : Array[String]
  allow_additional : Bool
  additional_schema : Schema?
  all_of : Array[Schema]
  any_of : Array[Schema]
  one_of : Array[Schema]
  disc_prop : String
  disc_map : Array[DiscriminatorEntry]
}

pub fn Schema::empty() -> Schema {
  {
    ref_name: "",
    type_mask: ty_any,
    nullable: false,
    min_len: -1,
    max_len: -1,
    format: FmtNone,
    enum_strs: [],
    const_str: "",
    has_min: false,
    minimum: 0.0,
    has_max: false,
    maximum: 0.0,
    excl_min: false,
    excl_max: false,
    multiple_of: 0.0,
    min_items: -1,
    max_items: -1,
    unique_items: false,
    items: None,
    prefix_items: [],
    properties: [],
    required: [],
    allow_additional: true,
    additional_schema: None,
    all_of: [],
    any_of: [],
    one_of: [],
    disc_prop: "",
    disc_map: [],
  }
}

pub fn schema_ref(name : String) -> Schema {
  { ..Schema::empty(), ref_name: name }
}

pub fn schema_string(
  min_len? : Int = -1,
  max_len? : Int = -1,
  format? : SchemaFormat = FmtNone,
  enum_strs? : Array[String] = [],
  const_str? : String = "",
  nullable? : Bool = false,
) -> Schema {
  let mask = if nullable { ty_string | ty_null } else { ty_string }
  {
    ..Schema::empty(),
    type_mask: mask,
    nullable,
    min_len,
    max_len,
    format,
    enum_strs,
    const_str,
  }
}

pub fn schema_int(
  min? : Int = -2147483647,
  max? : Int = 2147483647,
  multiple_of? : Double = 0.0,
  nullable? : Bool = false,
) -> Schema {
  let mask = if nullable { ty_int | ty_null } else { ty_int }
  let has_min = min != -2147483647
  let has_max = max != 2147483647
  {
    ..Schema::empty(),
    type_mask: mask,
    nullable,
    has_min,
    minimum: min.to_double(),
    has_max,
    maximum: max.to_double(),
    multiple_of,
  }
}

pub fn schema_number(
  min? : Double = -1.0e30,
  max? : Double = 1.0e30,
  excl_min? : Bool = false,
  multiple_of? : Double = 0.0,
) -> Schema {
  {
    ..Schema::empty(),
    type_mask: ty_number,
    has_min: min > -1.0e29,
    minimum: min,
    has_max: max < 1.0e29,
    maximum: max,
    excl_min,
    multiple_of,
  }
}

pub fn schema_bool(nullable? : Bool = false) -> Schema {
  let mask = if nullable { ty_bool | ty_null } else { ty_bool }
  { ..Schema::empty(), type_mask: mask, nullable }
}

pub fn schema_array(
  items : Schema,
  min_items? : Int = -1,
  max_items? : Int = -1,
  unique_items? : Bool = false,
) -> Schema {
  {
    ..Schema::empty(),
    type_mask: ty_array,
    min_items,
    max_items,
    unique_items,
    items: Some(items),
  }
}

pub fn schema_object(
  properties : Array[PropSchema],
  required : Array[String],
  allow_additional? : Bool = false,
  additional_schema? : Schema? = None,
) -> Schema {
  {
    ..Schema::empty(),
    type_mask: ty_object,
    properties,
    required,
    allow_additional,
    additional_schema,
  }
}

pub(all) struct ParamSpec {
  name : String
  location : ParamLocation
  required : Bool
  style : ParamStyle
  explode : Bool
  schema : Schema
}

pub(all) enum SecuritySchemeKind {
  OAuth2Bearer
  ApiKeyHeader(String)
  ApiKeyQuery(String)
  ApiKeyCookie(String)
  MutualTls
}

pub(all) struct SecurityScheme {
  name : String
  kind : SecuritySchemeKind
}

pub(all) struct SecurityTerm {
  scheme_name : String
  required_scopes : Array[String]
}

// SecurityRequirement is an AND of SecurityTerms; Operation.security is an OR of SecurityRequirements
pub(all) struct SecurityRequirement {
  terms : Array[SecurityTerm]
}

pub(all) struct OperationSpec {
  op_id : String
  method_ : HttpMethod
  params : Array[ParamSpec]
  body_required : Bool
  body_media_types : Array[String]
  body_schema : Schema?
  security : Array[SecurityRequirement]
}

pub(all) struct HeaderPair {
  name : String
  value : String
}

pub(all) struct HttpRequest {
  method_ : HttpMethod
  raw_path : String
  raw_query : String
  headers : Array[HeaderPair]
  body : String
  expected_status : Int
}

pub(all) struct ValidationOutcome {
  status : Int
  op_id : String
  error_code : Int
  coerced_count : Int
  schema_nodes : Int
  digest : UInt64
}
