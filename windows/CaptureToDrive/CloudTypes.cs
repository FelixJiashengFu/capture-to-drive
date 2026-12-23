namespace CaptureToDrive;

internal enum CloudProvider { Google, OneDrive }

// Id binds both the client registration and account. Label is for display only.
internal sealed record CloudAccount(CloudProvider Provider, string Id, string Label);

// Same identifier and immutable bytes on both destinations, including retries.
internal sealed record CloudFile(Guid Id, string Name, string ContentType, byte[] Data);
internal sealed record CloudReceipt(string Id, string Name, Uri? WebUrl = null);

// Only safe user-facing text; never include raw OAuth or HTTP responses.
internal sealed class CloudFailure(string message, bool retryable = false, bool requiresLogin = false) : Exception(message)
{
    public bool Retryable { get; } = retryable;
    public bool RequiresLogin { get; } = requiresLogin;
}
