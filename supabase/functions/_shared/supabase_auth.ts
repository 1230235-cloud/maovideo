export interface AuthenticatedProfile {
  id: string;
  email: string | null;
  display_name: string;
  role: "user" | "admin";
  is_active: boolean;
}

export interface SupabaseEnv {
  url: string;
  serviceRoleKey: string;
  anonKey: string;
}

export function getSupabaseEnv(): SupabaseEnv {
  const url = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? serviceRoleKey;

  if (!url || !serviceRoleKey || !anonKey) {
    throw new Error(
      "Missing SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY environment variables.",
    );
  }

  return {
    url: url.replace(/\/+$/, ""),
    serviceRoleKey,
    anonKey,
  };
}

export async function authenticateRequest(
  req: Request,
  env: SupabaseEnv,
): Promise<AuthenticatedProfile | null> {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader || !authHeader.startsWith("Bearer ")) {
    return null;
  }

  const jwt = authHeader.slice("Bearer ".length).trim();
  if (!jwt) return null;

  const userRes = await fetch(`${env.url}/auth/v1/user`, {
    headers: {
      apikey: env.anonKey,
      Authorization: `Bearer ${jwt}`,
    },
  });

  if (!userRes.ok) {
    return null;
  }

  const userData = (await userRes.json()) as { id?: string };
  if (!userData.id) {
    return null;
  }

  const profileUrl =
    `${env.url}/rest/v1/profiles?id=eq.${encodeURIComponent(userData.id)}&select=id,email,display_name,role,is_active&limit=1`;

  const profileRes = await fetch(profileUrl, {
    headers: {
      apikey: env.serviceRoleKey,
      Authorization: `Bearer ${env.serviceRoleKey}`,
    },
  });

  if (!profileRes.ok) {
    throw new Error(`Failed to fetch user profile (${profileRes.status})`);
  }

  const profiles = (await profileRes.json()) as AuthenticatedProfile[];
  return profiles[0] ?? null;
}

export async function postgrestRequest<T>(
  env: SupabaseEnv,
  pathAndQuery: string,
  options: {
    method?: string;
    body?: unknown;
    prefer?: string;
  } = {},
): Promise<T> {
  const headers: Record<string, string> = {
    apikey: env.serviceRoleKey,
    Authorization: `Bearer ${env.serviceRoleKey}`,
  };

  if (options.body !== undefined) {
    headers["Content-Type"] = "application/json";
  }
  if (options.prefer) {
    headers["Prefer"] = options.prefer;
  }

  const res = await fetch(`${env.url}/rest/v1/${pathAndQuery}`, {
    method: options.method ?? "GET",
    headers,
    body: options.body !== undefined ? JSON.stringify(options.body) : undefined,
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(
      `PostgREST ${options.method ?? "GET"} ${pathAndQuery} failed (${res.status}): ${text}`,
    );
  }

  const contentType = res.headers.get("content-type") ?? "";
  if (contentType.includes("application/json")) {
    return (await res.json()) as T;
  }
  return undefined as T;
}
