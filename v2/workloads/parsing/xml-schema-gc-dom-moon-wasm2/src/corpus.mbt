///|
pub struct XmlTestCase {
  name : String
  schema_idx : Int // 0 = purchase_order, 1 = mesh_manifest
  xml : String
  expect_err : Int // 0 = valid, 1 = WellFormedError, 2 = SchemaError
}

///|
pub fn get_xsd_schemas() -> Array[String] {
  let xsd_commerce =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema"
    #|           targetNamespace="urn:example:commerce:v2"
    #|           xmlns:tns="urn:example:commerce:v2"
    #|           elementFormDefault="qualified">
    #|  <xs:simpleType name="CurrencyCode">
    #|    <xs:restriction base="xs:string">
    #|      <xs:enumeration value="USD"/>
    #|      <xs:enumeration value="EUR"/>
    #|      <xs:enumeration value="GBP"/>
    #|      <xs:enumeration value="JPY"/>
    #|    </xs:restriction>
    #|  </xs:simpleType>
    #|
    #|  <xs:simpleType name="QuantityType">
    #|    <xs:restriction base="xs:integer">
    #|      <xs:minInclusive value="1"/>
    #|      <xs:maxInclusive value="10000"/>
    #|    </xs:restriction>
    #|  </xs:simpleType>
    #|
    #|  <xs:simpleType name="SkuCode">
    #|    <xs:restriction base="xs:string">
    #|      <xs:minLength value="4"/>
    #|      <xs:maxLength value="24"/>
    #|    </xs:restriction>
    #|  </xs:simpleType>
    #|
    #|  <xs:complexType name="MoneyAmount">
    #|    <xs:simpleContent>
    #|      <xs:extension base="xs:decimal">
    #|        <xs:attribute name="currency" type="tns:CurrencyCode" use="required"/>
    #|      </xs:extension>
    #|    </xs:simpleContent>
    #|  </xs:complexType>
    #|
    #|  <xs:complexType name="OrderMeta">
    #|    <xs:all>
    #|      <xs:element name="region" type="xs:NCName"/>
    #|      <xs:element name="priority" type="xs:integer" minOccurs="0"/>
    #|      <xs:element name="expedited" type="xs:boolean"/>
    #|    </xs:all>
    #|  </xs:complexType>
    #|
    #|  <xs:complexType name="LineItem">
    #|    <xs:sequence>
    #|      <xs:element name="sku" type="tns:SkuCode"/>
    #|      <xs:element name="title" type="xs:string"/>
    #|      <xs:element name="qty" type="tns:QuantityType"/>
    #|      <xs:element name="unitPrice" type="tns:MoneyAmount"/>
    #|      <xs:element name="notes" type="xs:string" minOccurs="0"/>
    #|    </xs:sequence>
    #|    <xs:attribute name="id" type="xs:ID" use="required"/>
    #|    <xs:attribute name="taxable" type="xs:boolean" use="optional"/>
    #|  </xs:complexType>
    #|
    #|  <xs:complexType name="PaymentBlock">
    #|    <xs:choice>
    #|      <xs:element name="cardLast4" type="xs:string"/>
    #|      <xs:element name="wireIban" type="xs:string"/>
    #|      <xs:element name="voucherCode" type="xs:NCName"/>
    #|    </xs:choice>
    #|  </xs:complexType>
    #|
    #|  <xs:complexType name="PurchaseOrderType">
    #|    <xs:sequence>
    #|      <xs:element name="meta" type="tns:OrderMeta"/>
    #|      <xs:element name="orderDate" type="xs:date"/>
    #|      <xs:element name="customerUri" type="xs:anyURI"/>
    #|      <xs:element name="items">
    #|        <xs:complexType>
    #|          <xs:sequence>
    #|            <xs:element name="item" type="tns:LineItem" minOccurs="1" maxOccurs="unbounded"/>
    #|          </xs:sequence>
    #|        </xs:complexType>
    #|      </xs:element>
    #|      <xs:element name="payment" type="tns:PaymentBlock"/>
    #|      <xs:element name="total" type="tns:MoneyAmount"/>
    #|    </xs:sequence>
    #|    <xs:attribute name="id" type="xs:ID" use="required"/>
    #|    <xs:attribute name="schemaVersion" type="xs:string" use="required" fixed="2.0"/>
    #|  </xs:complexType>
    #|
    #|  <xs:element name="purchaseOrder" type="tns:PurchaseOrderType"/>
    #|</xs:schema>
    #|

  let xsd_mesh =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema"
    #|           targetNamespace="urn:example:mesh:v1"
    #|           xmlns:m="urn:example:mesh:v1"
    #|           elementFormDefault="qualified">
    #|  <xs:simpleType name="PortNum">
    #|    <xs:restriction base="xs:integer">
    #|      <xs:minInclusive value="1"/>
    #|      <xs:maxInclusive value="65535"/>
    #|    </xs:restriction>
    #|  </xs:simpleType>
    #|
    #|  <xs:simpleType name="TlsMode">
    #|    <xs:restriction base="xs:string">
    #|      <xs:enumeration value="STRICT"/>
    #|      <xs:enumeration value="PERMISSIVE"/>
    #|      <xs:enumeration value="DISABLE"/>
    #|    </xs:restriction>
    #|  </xs:simpleType>
    #|
    #|  <xs:complexType name="ServiceEndpoint">
    #|    <xs:sequence>
    #|      <xs:element name="host" type="xs:string"/>
    #|      <xs:element name="port" type="m:PortNum"/>
    #|      <xs:element name="tls" type="m:TlsMode"/>
    #|      <xs:element name="healthUri" type="xs:anyURI"/>
    #|      <xs:element name="hookScript" type="xs:string" minOccurs="0"/>
    #|    </xs:sequence>
    #|    <xs:attribute name="id" type="xs:ID" use="required"/>
    #|    <xs:attribute name="weight" type="xs:integer" use="optional"/>
    #|  </xs:complexType>
    #|
    #|  <xs:complexType name="RoutingPolicy">
    #|    <xs:choice>
    #|      <xs:element name="roundRobin" type="xs:boolean"/>
    #|      <xs:element name="consistentHashKey" type="xs:NCName"/>
    #|      <xs:element name="leastConnCap" type="xs:integer"/>
    #|    </xs:choice>
    #|  </xs:complexType>
    #|
    #|  <xs:complexType name="MeshManifestType">
    #|    <xs:sequence>
    #|      <xs:element name="cluster" type="xs:NCName"/>
    #|      <xs:element name="revisionDate" type="xs:date"/>
    #|      <xs:element name="routing" type="m:RoutingPolicy"/>
    #|      <xs:element name="endpoint" type="m:ServiceEndpoint" minOccurs="1" maxOccurs="8"/>
    #|    </xs:sequence>
    #|    <xs:attribute name="id" type="xs:ID" use="required"/>
    #|    <xs:attribute name="apiVersion" type="xs:string" use="required" fixed="v1"/>
    #|  </xs:complexType>
    #|
    #|  <xs:element name="meshManifest" type="m:MeshManifestType"/>
    #|</xs:schema>
    #|

  [xsd_commerce, xsd_mesh]
}

///|
pub fn get_xml_test_cases() -> Array[XmlTestCase] {
  // Valid 1: Default xmlns, xs:all unordered, entity & numeric char refs, CDATA notes, card choice
  let valid_po_1 =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<!-- Enterprise Order #4401 -->
    #|<?audit-stamp origin="checkout-eu"?>
    #|<purchaseOrder xmlns="urn:example:commerce:v2" id="PO-4401" schemaVersion="2.0">
    #|  <meta>
    #|    <expedited>true</expedited>
    #|    <region>eu-central-1</region>
    #|    <priority>2</priority>
    #|  </meta>
    #|  <orderDate>2026-12-18</orderDate>
    #|  <customerUri>https://accounts.example.com/org/wasm-fyi</customerUri>
    #|  <items>
    #|    <item id="LI-001" taxable="true">
    #|      <sku>WASM-GC-001</sku>
    #|      <title>WebAssembly 3.0 &amp; GC Engine License &#x2014; Pro</title>
    #|      <qty>12</qty>
    #|      <unitPrice currency="USD">249.95</unitPrice>
    #|      <notes><![CDATA[Deliver <fast> & verify checksum >= 0x1000]]></notes>
    #|    </item>
    #|    <item id="LI-002" taxable="false">
    #|      <sku>SIMD-OPT-09</sku>
    #|      <title>Relaxed SIMD &quot;Turbo&quot; Pack &apos;26&#33;</title>
    #|      <qty>4</qty>
    #|      <unitPrice currency="EUR">199.00</unitPrice>
    #|    </item>
    #|    <item id="LI-003">
    #|      <sku>SUP-PREM-24</sku>
    #|      <title>24/7 SLA Support Tier</title>
    #|      <qty>1</qty>
    #|      <unitPrice currency="GBP">1200.50</unitPrice>
    #|    </item>
    #|  </items>
    #|  <payment>
    #|    <cardLast4>4242</cardLast4>
    #|  </payment>
    #|  <total currency="USD">4995.90</total>
    #|</purchaseOrder>
    #|

  // Valid 2: Prefixed namespace xmlns:po + nested prefix shadowing (xmlns:c re-scoped to same URI)
  let valid_po_2 =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<po:purchaseOrder xmlns:po="urn:example:commerce:v2" id="PO-9902" schemaVersion="2.0">
    #|  <po:meta>
    #|    <po:region>us-west-2</po:region>
    #|    <po:expedited>0</po:expedited>
    #|  </po:meta>
    #|  <po:orderDate>2026-11-04</po:orderDate>
    #|  <po:customerUri>urn:customer:enterprise:8812</po:customerUri>
    #|  <c:items xmlns:c="urn:example:commerce:v2">
    #|    <c:item id="LN-A1" taxable="1">
    #|      <c:sku>CORE-9900</c:sku>
    #|      <c:title>Cluster Compute Nodes</c:title>
    #|      <c:qty>64</c:qty>
    #|      <c:unitPrice currency="JPY">15000</c:unitPrice>
    #|    </c:item>
    #|  </c:items>
    #|  <po:payment>
    #|    <po:wireIban>DE89370400440532013000</po:wireIban>
    #|  </po:payment>
    #|  <po:total currency="JPY">960000</po:total>
    #|</po:purchaseOrder>
    #|

  // Valid 3: Mesh Manifest using default xmlns + CDATA Lua/JS hook script
  let valid_mesh_1 =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<meshManifest xmlns="urn:example:mesh:v1" id="MESH-PROD-01" apiVersion="v1">
    #|  <cluster>edge-global-prod</cluster>
    #|  <revisionDate>2026-12-18</revisionDate>
    #|  <routing>
    #|    <consistentHashKey>x_tenant_id</consistentHashKey>
    #|  </routing>
    #|  <endpoint id="EP-US-1" weight="60">
    #|    <host>10.20.1.10</host>
    #|    <port>8443</port>
    #|    <tls>STRICT</tls>
    #|    <healthUri>https://10.20.1.10:8443/healthz</healthUri>
    #|    <hookScript><![CDATA[if (req.status >= 500 && req.retries < 3) return retry();]]></hookScript>
    #|  </endpoint>
    #|  <endpoint id="EP-EU-1" weight="40">
    #|    <host>10.20.2.20</host>
    #|    <port>443</port>
    #|    <tls>PERMISSIVE</tls>
    #|    <healthUri>https://10.20.2.20/ready</healthUri>
    #|  </endpoint>
    #|</meshManifest>
    #|

  // Valid 4: Mesh Manifest with prefixed xmlns:m + leastConnCap choice
  let valid_mesh_2 =
    #|<m:meshManifest xmlns:m="urn:example:mesh:v1" id="MESH-STAGE-02" apiVersion="v1">
    #|  <m:cluster>staging-canary</m:cluster>
    #|  <m:revisionDate>2026-10-01</m:revisionDate>
    #|  <m:routing>
    #|    <m:leastConnCap>256</m:leastConnCap>
    #|  </m:routing>
    #|  <m:endpoint id="EP-STG-1">
    #|    <m:host>canary.internal.local</m:host>
    #|    <m:port>9000</m:port>
    #|    <m:tls>DISABLE</m:tls>
    #|    <m:healthUri>http://canary.internal.local:9000/ping</m:healthUri>
    #|  </m:endpoint>
    #|</m:meshManifest>
    #|

  // Well-Formedness Error 1: Mismatched closing tag
  let wf_err_mismatch =
    #|<purchaseOrder xmlns="urn:example:commerce:v2" id="PO-1" schemaVersion="2.0">
    #|  <meta><region>us</region><expedited>true</expedited></metas>
    #|</purchaseOrder>
    #|

  // Well-Formedness Error 2: Unbound namespace prefix
  let wf_err_unbound =
    #|<po:purchaseOrder xmlns:po="urn:example:commerce:v2" id="PO-2" schemaVersion="2.0">
    #|  <ghost:meta/>
    #|</po:purchaseOrder>
    #|

  // Well-Formedness Error 3: Duplicate expanded attribute QName across two prefixes bound to same URI
  let wf_err_dup_expanded =
    #|<root xmlns:a="urn:dup" xmlns:b="urn:dup" a:key="1" b:key="2"/>
    #|

  // Well-Formedness Error 4: Illegal '--' inside XML comment
  let wf_err_comment =
    #|<!-- invalid -- double hyphen --><root/>
    #|

  // Well-Formedness Error 5: Illegal UTF-16 surrogate numeric character reference
  let wf_err_surrogate =
    #|<root>bad surrogate &#xD800; char</root>
    #|

  // Schema Error 1: Sequence elements out of order
  let xsd_err_order =
    #|<purchaseOrder xmlns="urn:example:commerce:v2" id="PO-BAD-1" schemaVersion="2.0">
    #|  <orderDate>2026-12-18</orderDate>
    #|  <meta><region>us</region><expedited>true</expedited></meta>
    #|  <customerUri>https://x.test/u</customerUri>
    #|  <items><item id="I-1"><sku>ABCD</sku><title>X</title><qty>1</qty><unitPrice currency="USD">1.0</unitPrice></item></items>
    #|  <payment><cardLast4>1111</cardLast4></payment>
    #|  <total currency="USD">1.0</total>
    #|</purchaseOrder>
    #|

  // Schema Error 2: Facet violation (enumeration invalid currency "BTC")
  let xsd_err_enum =
    #|<purchaseOrder xmlns="urn:example:commerce:v2" id="PO-BAD-2" schemaVersion="2.0">
    #|  <meta><region>us</region><expedited>true</expedited></meta>
    #|  <orderDate>2026-12-18</orderDate>
    #|  <customerUri>https://x.test/u</customerUri>
    #|  <items><item id="I-2"><sku>ABCD</sku><title>X</title><qty>1</qty><unitPrice currency="BTC">1.0</unitPrice></item></items>
    #|  <payment><cardLast4>1111</cardLast4></payment>
    #|  <total currency="USD">1.0</total>
    #|</purchaseOrder>
    #|

  // Schema Error 3: minInclusive facet violation (qty=0 < 1)
  let xsd_err_min =
    #|<purchaseOrder xmlns="urn:example:commerce:v2" id="PO-BAD-3" schemaVersion="2.0">
    #|  <meta><region>us</region><expedited>true</expedited></meta>
    #|  <orderDate>2026-12-18</orderDate>
    #|  <customerUri>https://x.test/u</customerUri>
    #|  <items><item id="I-3"><sku>ABCD</sku><title>X</title><qty>0</qty><unitPrice currency="USD">1.0</unitPrice></item></items>
    #|  <payment><cardLast4>1111</cardLast4></payment>
    #|  <total currency="USD">1.0</total>
    #|</purchaseOrder>
    #|

  // Schema Error 4: Fixed attribute mismatch (schemaVersion="1.0" instead of "2.0")
  let xsd_err_fixed =
    #|<purchaseOrder xmlns="urn:example:commerce:v2" id="PO-BAD-4" schemaVersion="1.0">
    #|  <meta><region>us</region><expedited>true</expedited></meta>
    #|  <orderDate>2026-12-18</orderDate>
    #|  <customerUri>https://x.test/u</customerUri>
    #|  <items><item id="I-4"><sku>ABCD</sku><title>X</title><qty>2</qty><unitPrice currency="USD">5.0</unitPrice></item></items>
    #|  <payment><voucherCode>PROMO1</voucherCode></payment>
    #|  <total currency="USD">10.0</total>
    #|</purchaseOrder>
    #|

  // Schema Error 5: Duplicate xs:ID across two elements in same document
  let xsd_err_dup_id =
    #|<meshManifest xmlns="urn:example:mesh:v1" id="DUP-ID" apiVersion="v1">
    #|  <cluster>prod</cluster>
    #|  <revisionDate>2026-12-18</revisionDate>
    #|  <routing><roundRobin>true</roundRobin></routing>
    #|  <endpoint id="DUP-ID">
    #|    <host>10.0.0.1</host>
    #|    <port>8080</port>
    #|    <tls>STRICT</tls>
    #|    <healthUri>https://10.0.0.1:8080/ok</healthUri>
    #|  </endpoint>
    #|</meshManifest>
    #|

  [
    { name: "valid_po_1", schema_idx: 0, xml: valid_po_1, expect_err: 0 },
    { name: "valid_po_2", schema_idx: 0, xml: valid_po_2, expect_err: 0 },
    { name: "valid_mesh_1", schema_idx: 1, xml: valid_mesh_1, expect_err: 0 },
    { name: "valid_mesh_2", schema_idx: 1, xml: valid_mesh_2, expect_err: 0 },
    { name: "wf_err_mismatch", schema_idx: 0, xml: wf_err_mismatch, expect_err: 1 },
    { name: "wf_err_unbound", schema_idx: 0, xml: wf_err_unbound, expect_err: 1 },
    { name: "wf_err_dup_expanded", schema_idx: 0, xml: wf_err_dup_expanded, expect_err: 1 },
    { name: "wf_err_comment", schema_idx: 0, xml: wf_err_comment, expect_err: 1 },
    { name: "wf_err_surrogate", schema_idx: 0, xml: wf_err_surrogate, expect_err: 1 },
    { name: "xsd_err_order", schema_idx: 0, xml: xsd_err_order, expect_err: 2 },
    { name: "xsd_err_enum", schema_idx: 0, xml: xsd_err_enum, expect_err: 2 },
    { name: "xsd_err_min", schema_idx: 0, xml: xsd_err_min, expect_err: 2 },
    { name: "xsd_err_fixed", schema_idx: 0, xml: xsd_err_fixed, expect_err: 2 },
    { name: "xsd_err_dup_id", schema_idx: 1, xml: xsd_err_dup_id, expect_err: 2 },
  ]
}
