const encoder = new TextEncoder();

export function validateWorkspaceReadResult(result, expectedFilename) {
  if (!result || typeof result !== "object" || Array.isArray(result) ||
      Object.keys(result).length !== 5 || result.ok !== true ||
      result.filename !== expectedFilename || typeof result.content !== "string" ||
      encoder.encode(result.content).byteLength > 8192 ||
      !Number.isInteger(result.size_bytes) || result.size_bytes < 0 || result.size_bytes > 8192 ||
      typeof result.file_sha256 !== "string" || !/^[a-f0-9]{64}$/.test(result.file_sha256)) {
    return null;
  }
  return {
    ok: true,
    filename: result.filename,
    content: result.content,
    size_bytes: result.size_bytes,
    file_sha256: result.file_sha256,
  };
}
