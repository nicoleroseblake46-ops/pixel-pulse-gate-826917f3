import { createContext, useContext, useEffect, useState, ReactNode } from "react";
import { Session, User } from "@supabase/supabase-js";
import { supabase } from "@/integrations/supabase/client";

interface AuthCtx {
  user: User | null;
  session: Session | null;
  loading: boolean;
  signOut: () => Promise<void>;
}

const Ctx = createContext<AuthCtx>({ user: null, session: null, loading: true, signOut: async () => {} });

export const AuthProvider = ({ children }: { children: ReactNode }) => {
  const [session, setSession] = useState<Session | null>(null);
  const [user, setUser] = useState<User | null>(null);
  const [loading, setLoading] = useState(true);
  const [clockOff, setClockOff] = useState<number | null>(null);

  useEffect(() => {
    let cancelled = false;

    const enforceBan = async (s: Session | null) => {
      if (!s?.user) {
        if (!cancelled) { setSession(null); setUser(null); setLoading(false); }
        return;
      }
      const { data } = await supabase.from("profiles").select("banned_at").eq("id", s.user.id).maybeSingle();
      if (cancelled) return;
      if (data?.banned_at) {
        await supabase.auth.signOut();
        if (!cancelled) { setSession(null); setUser(null); setLoading(false); }
        return;
      }
      setSession(s);
      setUser(s.user);
      setLoading(false);
    };

    // Set listener FIRST
    // Never await Supabase calls inside this callback (it can deadlock the auth
    // client and cause a refresh/sign-out loop). Token refreshes just update state.
    const { data: sub } = supabase.auth.onAuthStateChange((event, s) => {
      if (event === "TOKEN_REFRESHED" || event === "USER_UPDATED") {
        if (!cancelled) { setSession(s); setUser(s?.user ?? null); }
        return;
      }
      setTimeout(() => { enforceBan(s); }, 0);
    });
    // Detect device clock skew: if the device clock is far off, every sign-in
    // token looks expired, which causes an endless refresh loop and sign-out.
    fetch(`${import.meta.env.VITE_SUPABASE_URL}/auth/v1/health`, {
      headers: { apikey: import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY },
    }).then((r) => {
      const d = r.headers.get("date");
      if (!d) return;
      const skew = Math.abs(Date.now() - new Date(d).getTime());
      if (skew > 120000) setClockOff(Math.round(skew / 60000));
    }).catch(() => {});
    // Then fetch existing session
    supabase.auth.getSession().then(({ data: { session } }) => {
      enforceBan(session);
    });
    return () => { cancelled = true; sub.subscription.unsubscribe(); };
  }, []);

  const signOut = async () => { await supabase.auth.signOut(); };

  return <Ctx.Provider value={{ user, session, loading, signOut }}>{clockOff !== null && (
        <div role="alert" className="fixed bottom-3 left-1/2 z-[100] w-[min(92vw,520px)] -translate-x-1/2 rounded-md border border-destructive bg-background p-3 text-sm shadow-lg">
          Your device clock is about {clockOff} minutes off. This signs you out right after you sign in. Set your device date and time to automatic, then reload this page.
        </div>
      )}
      {children}</Ctx.Provider>;
};

export const useAuth = () => useContext(Ctx);
