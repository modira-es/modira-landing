-- 212 · storage_path_is_released solo la usan triggers SECURITY DEFINER:
-- no debe poder llamarse desde la API (permitiría sondear rutas de Storage).
BEGIN;
REVOKE EXECUTE ON FUNCTION public.storage_path_is_released(TEXT, TEXT) FROM authenticated;
COMMIT;
