package com.shortify.sdk;

import com.google.gson.JsonElement;

/** HTTP status is zero when no HTTP response was received. Retry-After is in seconds. */
public final class ShortifyException extends RuntimeException {
    private final int status;
    private final String code;
    private final String requestId;
    private final Long retryAfter;
    private final JsonElement details;

    ShortifyException(int status, String code, String message, String requestId, Long retryAfter, JsonElement details) {
        super(message);
        this.status = status;
        this.code = code;
        this.requestId = requestId;
        this.retryAfter = retryAfter;
        this.details = details;
    }

    public int status() { return status; }
    public String code() { return code; }
    public String requestId() { return requestId; }
    public Long retryAfter() { return retryAfter; }
    public JsonElement details() { return details; }
}
