// Copyright 2026 uds-takserver authors
// SPDX-License-Identifier: GPL-3.0-only

// Runs inside the cloudtak-tiles pod (read from stdin by tests/cloudtak-tiles.sh).
// Stores a one-tile PMTiles archive (tile 0/0/0, a 1x1 PNG) in the file store,
// asks the tile server for that tile with a token signed the way CloudTAK signs
// them, checks the bytes that come back, and deletes the archive.
import * as S3 from "@aws-sdk/client-s3";
import jwt from "jsonwebtoken";

const env = process.env;
for (const name of ["ASSET_BUCKET", "AWS_S3_Endpoint", "AWS_S3_AccessKeyId", "AWS_S3_SecretAccessKey", "SigningSecret"]) {
  if (!env[name]) throw new Error(name + " is not set in the tile server container");
}

const png = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==", "base64");
const varint = (n) => {
  const out = [];
  while (n >= 0x80) { out.push((n & 0x7f) | 0x80); n = Math.floor(n / 128); }
  out.push(n);
  return Buffer.from(out);
};
// PMTiles v3, uncompressed: header (127 bytes), root directory, metadata, tile data.
const dir = Buffer.concat([varint(1), varint(0), varint(1), varint(png.length), varint(1)]);
const meta = Buffer.from("{}");
const header = Buffer.alloc(127);
header.write("PMTiles", 0, "latin1");
header[7] = 3;
const u64 = (value, at) => header.writeBigUInt64LE(BigInt(value), at);
const metaOffset = 127 + dir.length;
u64(127, 8); u64(dir.length, 16); u64(metaOffset, 24); u64(meta.length, 32);
u64(0, 40); u64(0, 48); u64(metaOffset + meta.length, 56); u64(png.length, 64);
u64(1, 72); u64(1, 80); u64(1, 88);
header[96] = 1; header[97] = 1; header[98] = 1; header[99] = 2;
header.writeInt32LE(-1800000000, 102); header.writeInt32LE(-850000000, 106);
header.writeInt32LE(1800000000, 110); header.writeInt32LE(850000000, 114);
const archive = Buffer.concat([header, dir, meta, png]);

const client = new S3.S3Client({
  region: env.AWS_REGION, endpoint: env.AWS_S3_Endpoint, forcePathStyle: true,
  requestChecksumCalculation: "WHEN_REQUIRED", responseChecksumValidation: "WHEN_REQUIRED",
  credentials: { accessKeyId: env.AWS_S3_AccessKeyId, secretAccessKey: env.AWS_S3_SecretAccessKey },
});
const name = "uds-takserver-test-" + Date.now() + "-" + Math.random().toString(16).slice(2);
const Key = "public/" + name + ".pmtiles";
const Bucket = env.ASSET_BUCKET;

await client.send(new S3.PutObjectCommand({ Bucket, Key, Body: archive }));
try {
  const token = jwt.sign({ access: "user", email: "uds-takserver-test@example.test" }, env.SigningSecret, { expiresIn: "5m" });
  const res = await fetch("http://localhost:5002/tiles/public/" + name + "/tiles/0/0/0.png?token=" + token,
    { signal: AbortSignal.timeout(20000) });
  const body = Buffer.from(await res.arrayBuffer());
  if (res.status !== 200) throw new Error("the tile server answered " + res.status + ": " + body.toString("utf8").slice(0, 200));
  const type = res.headers.get("content-type") || "";
  if (!type.startsWith("image/png")) throw new Error("unexpected content type " + type);
  if (!body.equals(png)) throw new Error("the tile bytes do not match the stored tile");
  console.log("tile server: served tile 0/0/0 (" + body.length + " bytes, " + type + ") from an archive in the file store");
} finally {
  await client.send(new S3.DeleteObjectCommand({ Bucket, Key }));
}
