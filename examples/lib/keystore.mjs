// Minimal Web3 Secret Storage (keystore v3) decryption, so the demo scripts
// can use the project's encrypted Foundry keystores directly — no private
// key ever sits in a file, an env var, or this repository in plaintext.
//
// Supports the two KDFs `cast wallet import` writes: scrypt and pbkdf2,
// with aes-128-ctr decryption and the standard keccak MAC check.
import { createDecipheriv, pbkdf2Sync, scryptSync } from "node:crypto";
import { readFileSync } from "node:fs";
import { keccak256, toHex } from "viem";

export function decryptKeystore(keystorePath, password) {
  const ks = JSON.parse(readFileSync(keystorePath, "utf8"));
  const crypto = ks.crypto ?? ks.Crypto;
  const kdf = crypto.kdf;
  const kdfparams = crypto.kdfparams;
  const salt = Buffer.from(kdfparams.salt.replace(/^0x/, ""), "hex");

  let derived;
  if (kdf === "scrypt") {
    derived = scryptSync(password, salt, kdfparams.dklen, {
      N: kdfparams.n,
      r: kdfparams.r,
      p: kdfparams.p,
      maxmem: 1024 * 1024 * 1024,
    });
  } else if (kdf === "pbkdf2") {
    derived = pbkdf2Sync(password, salt, kdfparams.c, kdfparams.dklen, "sha256");
  } else {
    throw new Error(`unsupported keystore kdf: ${kdf}`);
  }

  const ciphertext = Buffer.from(crypto.ciphertext.replace(/^0x/, ""), "hex");
  const mac = keccak256(toHex(Buffer.concat([derived.subarray(16, 32), ciphertext])));
  if (mac.toLowerCase() !== ("0x" + crypto.mac).toLowerCase()) {
    throw new Error("keystore MAC mismatch — wrong password or corrupt file");
  }

  const iv = Buffer.from(crypto.cipherparams.iv.replace(/^0x/, ""), "hex");
  const decipher = createDecipheriv("aes-128-ctr", derived.subarray(0, 16), iv);
  const privateKey = Buffer.concat([decipher.update(ciphertext), decipher.final()]);
  return "0x" + privateKey.toString("hex");
}

export function readPassword(passwordFile, label) {
  const lines = readFileSync(passwordFile, "utf8").split("\n");
  for (const line of lines) {
    const [k, ...rest] = line.split("=");
    if (k === label) return rest.join("=").trim();
  }
  throw new Error(`password label "${label}" not found in ${passwordFile}`);
}
