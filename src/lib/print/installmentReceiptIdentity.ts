export type InstallmentReceiptActorProfile = {
  id: string;
  full_name: string | null;
  role: string;
  adda_id: string | null;
};

/** Keeps receipt identity scoped to the payment's active Adda without exposing profile IDs. */
export function resolveInstallmentReceiptActorName(
  actorId: string | null,
  activeAddaId: string | null,
  profile: InstallmentReceiptActorProfile | null | undefined,
  fallback = "Authorized User",
): string {
  const safeFallback = fallback.trim() || "Authorized User";
  if (!actorId || !activeAddaId || !profile || profile.id !== actorId) return safeFallback;

  const supportedRole = profile.role === "super_admin"
    || profile.role === "adda_admin"
    || profile.role === "operator";
  const belongsToActiveAdda = profile.role === "super_admin" || profile.adda_id === activeAddaId;
  if (!supportedRole || !belongsToActiveAdda) return safeFallback;

  return profile.full_name?.trim() || safeFallback;
}
