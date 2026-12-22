const encoder = new TextEncoder();

export async function validateWorkspaceReadResult(result, expectedFilename) {
  if (!result || typeof result !== "object" || Array.isArray(result) ||
      Object.keys(result).length !== 5 || result.ok !== true ||
      result.filename !== expectedFilename || typeof result.content !== "string" ||
      encoder.encode(result.content).byteLength > 8192 ||
      !Number.isInteger(result.size_bytes) || result.size_bytes < 0 || result.size_bytes > 8192 ||
      typeof result.file_sha256 !== "string" || !/^[a-f0-9]{64}$/.test(result.file_sha256)) {
    return null;
  }
  const contentBytes = encoder.encode(result.content);
  if (result.size_bytes !== contentBytes.byteLength) return null;
  const digest = await crypto.subtle.digest("SHA-256", contentBytes);
  const fileSha256 = [...new Uint8Array(digest)]
    .map((value) => value.toString(16).padStart(2, "0"))
    .join("");
  if (result.file_sha256 !== fileSha256) return null;
  return {
    ok: true,
    filename: result.filename,
    content: result.content,
    size_bytes: result.size_bytes,
    file_sha256: result.file_sha256,
  };
}
