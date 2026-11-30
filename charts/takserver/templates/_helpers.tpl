{{/*
Copyright 2026 uds-takserver authors
SPDX-License-Identifier: GPL-3.0-only
*/}}

{{/*
One openIdDiscoveryConfiguration. TAK picks an entry at random when more
than one is present, and authServer.issuer is a key file path, not a URL.
The secrets stay ${TAK_OIDC_CLIENT_SECRET} and ${TAK_KEYSTORE_PASS} so an
init container can envsubst them from Secrets takserver-sso and
takserver-keystore. envsubst does not treat the group regex as a variable.
groupprefix is stored lowercased (OAuthAuthenticator) and
LdapAuthenticator.applyGroupPrefixFilter lowercases the claim before
startsWith, so /tak/ matches /TAK/... The regex is compiled
CASE_INSENSITIVE, so ^/TAK/(.+)$ captures the original segment.
*/}}
{{- define "takserver.oauth" -}}
<oauth oauthUseGroupCache="false" useTakServerLoginPage="false" usernameClaim="preferred_username" groupsClaim="groups" groupprefix="/tak/" groupNameExtractorRegex="^/TAK/(.+)$" readGroupSuffix="_READ" writeGroupSuffix="_WRITE" adminTokenClaimName="groups" adminTokenClaimValue="{{ .Values.sso.adminGroup }}">
            <openIdDiscoveryConfiguration name="UDS SSO" clientId="{{ .Values.sso.clientId }}" secret="${TAK_OIDC_CLIENT_SECRET}" redirectUri="https://takserver.{{ .Values.domain }}/login/redirect" configurationUri="https://sso.{{ .Values.domain }}/realms/uds/.well-known/openid-configuration" trustAllCerts="false"/>
        </oauth>
{{- end -}}

{{- define "takserver.redirectUri" -}}
https://takserver.{{ .Values.domain }}/login/redirect
{{- end -}}

{{/*
The 8447 browser connector. With backendTLS it serves TLS from its own
keystore, issued at deploy time for the in-cluster Service name, and the
tenant gateway verifies it. TAK reports any tls="false" connector as a
non-secure port, so the plaintext form is only for backendTLS.enabled=false.
*/}}
{{- define "takserver.webConnector" -}}
{{- if .Values.api.web.backendTLS.enabled -}}
		<connector port="{{ .Values.api.web.port }}" clientAuth="false" keystore="JKS" keystoreFile="certs/files/{{ .Values.api.web.backendTLS.keystore }}" keystorePass="${TAK_KEYSTORE_PASS}" enableAdminUI="true" enableWebtak="true" enableNonAdminUI="true" _name="web_https"/>
{{- else -}}
		<connector port="{{ .Values.api.web.port }}" tls="false" clientAuth="false" enableAdminUI="true" enableWebtak="true" enableNonAdminUI="true" _name="web_http"/>
{{- end -}}
{{- end -}}

{{/*
remoteServiceAccount line for an Ingress rule from a TAK workload, looked up
by its app label in workloadServiceAccounts. Fails the render for a client
with no entry, so a new flow cannot drop the identity check.
Usage: include "takserver.remoteServiceAccount" (list $ "takserver-api")
*/}}
{{- define "takserver.remoteServiceAccount" -}}
{{- $root := index . 0 -}}
{{- $app := index . 1 -}}
{{- $sa := index $root.Values.workloadServiceAccounts $app | default "" -}}
{{- if not $sa -}}
{{- fail (printf "workloadServiceAccounts has no entry for %s" $app) -}}
{{- end -}}
{{- if and (ne (include "takserver.identityPhase" $root) "shared") (has $app (list "takserver-api" "takserver-messaging" "takserver-config" "takserver-plugins")) -}}
{{- $sa = $app -}}
{{- end -}}
remoteServiceAccount: {{ $sa | quote }}
{{- end -}}

{{/*
"true" when the tak-health client-port checks are on, else empty. A Zarf
package value set with --set-values can arrive as the string "false",
which Helm treats as true, so compare the text.
*/}}
{{- define "takserver.healthEnabled" -}}
{{- if eq (toString .Values.health.enabled) "true" }}true{{ end }}
{{- end -}}

{{- define "takserver.identityPhase" -}}
{{- $phase := .Values.workloadIdentityPhase -}}
{{- if not (has $phase (list "shared" "transition" "strict" "rollback")) -}}
{{- fail "workloadIdentityPhase must be shared, transition, strict or rollback" -}}
{{- end -}}
{{- $phase -}}
{{- end -}}

{{/*
CoreConfig sections rendered from .Values.coreConfig. prereqs.yaml puts each
one where files/config/CoreConfig.xml has the matching TAK_* marker. With the
default values every section renders the text the file used to carry, so the
ConfigMap is unchanged for an install that sets none of them.

Every value goes through `html`, which escapes the five characters XML
reserves, so a value cannot close its attribute or add an element.
*/}}
{{/*
A whole number at or above .min, or the render fails with the value's path.
Helm's own int conversion turns "abc" into 0 and 2.9 into 2 without a word,
which would deploy a pool of zero connections from a typing mistake.
*/}}
{{- define "takserver.coreConfig.int" -}}
{{- $value := .value -}}
{{- if not (or (kindIs "int" $value) (kindIs "int64" $value) (kindIs "float64" $value)) -}}
{{- fail (printf "coreConfig.%s must be a whole number, got %q" .path (toString $value)) -}}
{{- end -}}
{{- if ne (float64 $value) (floor (float64 $value)) -}}
{{- fail (printf "coreConfig.%s must be a whole number, got %v" .path $value) -}}
{{- end -}}
{{- if lt (float64 $value) (float64 .min) -}}
{{- fail (printf "coreConfig.%s must be at least %d, got %v" .path (int .min) $value) -}}
{{- end -}}
{{- if and (hasKey . "max") (gt (float64 $value) (float64 .max)) -}}
{{- fail (printf "coreConfig.%s must be at most %d, got %v" .path (int .max) $value) -}}
{{- end -}}
{{- int64 $value -}}
{{- end -}}

{{/* true or false, or the render fails with the value's path. */}}
{{- define "takserver.coreConfig.bool" -}}
{{- if not (kindIs "bool" .value) -}}
{{- fail (printf "coreConfig.%s must be true or false, got %q" .path (toString .value)) -}}
{{- end -}}
{{- .value -}}
{{- end -}}

{{- define "takserver.coreConfig.submission" -}}
{{- with .Values.coreConfig.submission -}}
{{ "\t" }}<submission ignoreStaleMessages="{{ include "takserver.coreConfig.bool" (dict "path" "submission.ignoreStaleMessages" "value" .ignoreStaleMessages) }}" validateXml="{{ include "takserver.coreConfig.bool" (dict "path" "submission.validateXml" "value" .validateXml) }}"/>
{{- end -}}
{{- end -}}

{{- define "takserver.coreConfig.subscription" -}}
{{ "\t" }}<subscription reloadPersistent="{{ include "takserver.coreConfig.bool" (dict "path" "subscription.reloadPersistent" "value" .Values.coreConfig.subscription.reloadPersistent) }}">
{{- end -}}

{{- define "takserver.coreConfig.repository" -}}
{{- with .Values.coreConfig.repository -}}
{{ "\t" }}<repository enable="true" numDbConnections="{{ include "takserver.coreConfig.int" (dict "path" "repository.numDbConnections" "value" .numDbConnections "min" 1) }}" primaryKeyBatchSize="{{ include "takserver.coreConfig.int" (dict "path" "repository.primaryKeyBatchSize" "value" .primaryKeyBatchSize "min" 1) }}" insertionBatchSize="{{ include "takserver.coreConfig.int" (dict "path" "repository.insertionBatchSize" "value" .insertionBatchSize "min" 1) }}">
{{- end -}}
{{- end -}}

{{/*
connectionPoolAutoSize and numDbConnections stay as fixed text. TAK Server
5.7-RELEASE-14 does not read either attribute on <repeater>: its schema does
not define them and its loader drops them. They are kept so the rendered file
is unchanged, and are not values because they would do nothing.
*/}}
{{- define "takserver.coreConfig.repeater" -}}
{{- with .Values.coreConfig.repeater -}}
{{ "\t" }}<repeater connectionPoolAutoSize="false" enable="{{ include "takserver.coreConfig.bool" (dict "path" "repeater.enabled" "value" .enabled) }}" numDbConnections="400" periodMillis="{{ include "takserver.coreConfig.int" (dict "path" "repeater.periodMillis" "value" .periodMillis "min" 1) }}" staleDelayMillis="{{ include "takserver.coreConfig.int" (dict "path" "repeater.staleDelayMillis" "value" .staleDelayMillis "min" 1) }}">
{{- end -}}
{{- end -}}

{{- define "takserver.coreConfig.dissemination" -}}
{{- with .Values.coreConfig.dissemination -}}
{{ "\t" }}<dissemination smartRetry="{{ include "takserver.coreConfig.bool" (dict "path" "dissemination.smartRetry" "value" .smartRetry) }}" enabled="{{ include "takserver.coreConfig.bool" (dict "path" "dissemination.enabled" "value" .enabled) }}"/>
{{- end -}}
{{- end -}}

{{- define "takserver.coreConfig.buffer" -}}
{{- with .Values.coreConfig.buffer -}}
{{ "\t\t" }}<latestSA enable="{{ include "takserver.coreConfig.bool" (dict "path" "buffer.latestSA" "value" .latestSA) }}" />
{{ "\t\t" }}<queue missionUidLimit="{{ include "takserver.coreConfig.int" (dict "path" "buffer.missionUidLimit" "value" .missionUidLimit "min" 1) }}" missionContentLimit="{{ include "takserver.coreConfig.int" (dict "path" "buffer.missionContentLimit" "value" .missionContentLimit "min" 1) }}" />
{{- end -}}
{{- end -}}

{{/*
Subject name entries the server stamps on certificates it signs at
enrollment. They must match the CA subject (certs.organization and
certs.organizationalUnit), so they default to the values this chart has
always written.
*/}}
{{- define "takserver.coreConfig.nameEntries" -}}
{{- range $index, $entry := .Values.coreConfig.certificateSigning.nameEntries -}}
{{- if $index }}{{ "\n" }}{{ end -}}
{{ "\t\t\t\t" }}<nameEntry name="{{ $entry.name | toString | html }}" value="{{ $entry.value | toString | html }}"/>
{{- end -}}
{{- end -}}

{{- define "takserver.coreConfig.validityDays" -}}
{{ "\t\t\t" }}validityDays="{{ include "takserver.coreConfig.int" (dict "path" "certificateSigning.validityDays" "value" .Values.coreConfig.certificateSigning.validityDays "min" 1) }}"
{{- end -}}

{{- define "takserver.coreConfig.federation" -}}
{{- with .Values.coreConfig.federation -}}
{{ "\t" }}<federation allowFederatedDelete="{{ include "takserver.coreConfig.bool" (dict "path" "federation.allowFederatedDelete" "value" .allowFederatedDelete) }}" allowMissionFederation="{{ include "takserver.coreConfig.bool" (dict "path" "federation.allowMissionFederation" "value" .allowMissionFederation) }}" enableFederation="{{ include "takserver.coreConfig.bool" (dict "path" "federation.enabled" "value" .enabled) }}">
{{- end -}}
{{- end -}}

{{/*
The listener ports stay 9000 and 9001: the Services and network policies name
them. Only whether each protocol is served is a value.
*/}}
{{- define "takserver.coreConfig.federationServer" -}}
{{- with .Values.coreConfig.federation -}}
{{ "\t" }}  <federation-server port="9000" v1enabled="{{ include "takserver.coreConfig.bool" (dict "path" "federation.v1Enabled" "value" .v1Enabled) }}" v2port="9001" v2enabled="{{ include "takserver.coreConfig.bool" (dict "path" "federation.v2Enabled" "value" .v2Enabled) }}">
{{- end -}}
{{- end -}}

{{/*
Outgoing connections and trusted federate CAs. CoreConfig.xsd orders the
children of <federation> as federation-server, federation-outgoing,
fileFilter, federateCA, so an empty fileFilter is written before the first
federateCA. A fingerprint is the CA certificate's SHA-256 in the form
`openssl x509 -fingerprint -sha256` prints.
*/}}
{{- define "takserver.coreConfig.federationPeers" -}}
{{- with .Values.coreConfig.federation -}}
{{- range .outgoing }}
{{- if not (and .name .address .port) }}{{ fail "coreConfig.federation.outgoing entries need name, address and port" }}{{ end }}
{{ "\t" }}  <federation-outgoing displayName="{{ .name | toString | html }}" address="{{ .address | toString | html }}" port="{{ include "takserver.coreConfig.int" (dict "path" "federation.outgoing[].port" "value" .port "min" 1 "max" 65535) }}" enabled="{{ if hasKey . "enabled" }}{{ include "takserver.coreConfig.bool" (dict "path" "federation.outgoing[].enabled" "value" .enabled) }}{{ else }}true{{ end }}" protocolVersion="{{ include "takserver.coreConfig.int" (dict "path" "federation.outgoing[].protocolVersion" "value" (default 2 .protocolVersion) "min" 1 "max" 2) }}" reconnectInterval="{{ include "takserver.coreConfig.int" (dict "path" "federation.outgoing[].reconnectInterval" "value" (default 30 .reconnectInterval) "min" 1) }}"/>
{{- end }}
{{- if .federateCAs }}
{{ "\t" }}  <fileFilter/>
{{- end }}
{{- range .federateCAs }}
{{- if not (regexMatch "^([0-9A-F]{2}:){31}[0-9A-F]{2}$" (toString .fingerprint)) }}{{ fail "coreConfig.federation.federateCAs fingerprint must be an upper-case, colon-separated SHA-256" }}{{ end }}
{{ "\t" }}  <federateCA fingerprint="{{ .fingerprint }}" maxHops="{{ include "takserver.coreConfig.int" (dict "path" "federation.federateCAs[].maxHops" "value" (default -1 .maxHops) "min" -1) }}">
{{- range .inboundGroups }}
{{ "\t" }}    <inboundGroup>{{ . | toString | html }}</inboundGroup>
{{- end }}
{{- range .outboundGroups }}
{{ "\t" }}    <outboundGroup>{{ . | toString | html }}</outboundGroup>
{{- end }}
{{ "\t" }}  </federateCA>
{{- end }}
{{- if or .outgoing .federateCAs }}{{ "\n" }}{{ end }}
{{- end -}}
{{- end -}}
