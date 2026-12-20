package main

const katZoneFile = `
$ORIGIN example.com.
$TTL 2d4h30m

@   IN  SOA ns1.example.com. hostmaster (
            2026121801 ; serial
            1h         ; refresh
            15m        ; retry
            2w         ; expire
            300 )      ; minimum

        IN  NS  ns1
        IN  NS  ns2.example.org.
@       300 IN MX 10 mail
www     IN  A   192.0.2.10
        IN  AAAA 2001:db8::1
        IN  TXT "v=spf1 \"include:_spf\" \065\066" "~all"

$ORIGIN corp.example.com.
api     IN  CNAME www.example.com.
_grpc._tcp IN SRV 10 50 8443 grpc-01
`

const corpZoneFile = `
$ORIGIN cloud.example.net.
$TTL 1h

@       IN  SOA ns1.cloud.example.net. dnsadmin.cloud.example.net. (
                2026121842 ; serial number
                3600       ; refresh (1 hour)
                600        ; retry (10 minutes)
                1209600    ; expire (2 weeks)
                300 )      ; minimum TTL (5 minutes)

        IN  NS  ns1
        IN  NS  ns2
        IN  NS  ns3.dns-backup.org.
        IN  MX  10 mx1
        IN  MX  20 mx2
        IN  MX  50 mx3.relay.example.org.
        IN  A   198.51.100.10
        IN  AAAA 2001:db8:100::10
        IN  CAA 0 issue "letsencrypt.org"
        IN  CAA 0 iodef "mailto:security@example.net"
        IN  TXT "v=spf1 ip4:198.51.100.0/24 include:_spf.example.net -all"

ns1     300 IN A    198.51.100.2
        300 IN AAAA 2001:db8:100::2
ns2     300 IN A    198.51.100.3
        300 IN AAAA 2001:db8:100::3
mx1     IN  A       198.51.100.25
        IN  AAAA    2001:db8:100::25
mx2     IN  A       198.51.100.26
        IN  AAAA    2001:db8:100::26

edge    IN  A       198.51.100.40
        IN  A       198.51.100.41
        IN  AAAA    2001:db8:100::40
cdn     IN  CNAME   edge
portal  IN  CNAME   edge.cloud.example.net.
_dmarc  IN  TXT     "v=DMARC1; p=reject; rua=mailto:dmarc@example.net; pct=100"
_acme-challenge IN TXT "token-\048\049\050-proof" "part2"

$ORIGIN us-east.cloud.example.net.
@       15m IN A    203.0.113.10
        15m IN AAAA 2001:db8:200:1::10
gw-01   60  IN A    203.0.113.11
gw-02   60  IN A    203.0.113.12
lb      IN  CNAME   gw-01
_https._tcp IN SRV  0 100 443 gw-01
            IN SRV  0 100 443 gw-02
_grpc._tcp  IN SRV  10 50 9090 api-01

$ORIGIN eu-west.cloud.example.net.
$TTL 30m
@       IN  A       203.0.113.100
        IN  AAAA    2001:db8:300::100
worker1 IN  A       203.0.113.101
worker2 IN  A       203.0.113.102
worker3 IN  A       203.0.113.103
db-pri  IN  A       203.0.113.110
db-rep  IN  CNAME   db-pri
notes   IN  TXT     "escaped \"quote\" and \\backslash\\ inside TXT"

$ORIGIN 100.51.198.in-addr.arpa.
$TTL 1d
2       IN  PTR     ns1.cloud.example.net.
3       IN  PTR     ns2.cloud.example.net.
10      IN  PTR     cloud.example.net.
25      IN  PTR     mx1.cloud.example.net.
26      IN  PTR     mx2.cloud.example.net.
40      IN  PTR     edge.cloud.example.net.
`
