import { AuthProvider } from "@/contexts/AuthContext";
import Auth from "./Auth";

/* /auth con su proveedor de sesión: chunk diferido (Supabase Auth solo aquí). */
export default function AuthRoute() {
  return (
    <AuthProvider>
      <Auth />
    </AuthProvider>
  );
}
