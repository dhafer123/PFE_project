# Authentication workflow (AI Core)

This document summarizes how authentication works end-to-end across the Flutter app and Django backend.

## 1) Overview

- The app uses JWT-based authentication (access + refresh tokens).
- Registration is handled by Django, login/refresh by SimpleJWT.
- After login, the app fetches the user profile and routes based on onboarding status.
- Tokens are held in memory in the Flutter ApiClient (no persistent storage).

## 2) Client-side flow (Flutter)

1. User opens the app and sees Login/Register.
2. Register: app calls the register endpoint, then immediately logs in with the same credentials.
3. Login: app calls login endpoint, stores access/refresh tokens in memory.
4. App calls /api/me/ to load profile and onboarding status.
5. Router redirects:
   - Not logged in -> /login
   - Logged in + onboarding incomplete -> /onboarding
   - Logged in + onboarding done -> /home
6. Logout clears auth state in memory and navigates back to /login.

## 3) Backend endpoints

- POST /api/auth/register/ (Django RegisterView)
  - Requires username, email, password, password2
  - Validates password match, creates user
- POST /api/auth/login/ (SimpleJWT TokenObtainPairView)
  - Returns access + refresh tokens
- POST /api/auth/refresh/ (SimpleJWT TokenRefreshView)
  - Returns new access token
- GET /api/me/ (UserProfileView)
  - Returns profile + computed fields
- PATCH /api/me/ (UserProfileView)
  - Updates onboarding preferences and profile fields

## 4) Token lifecycle

- Access token is attached to every request via Dio interceptor.
- If a request returns 401 and a refresh token exists, the app refreshes and retries once.
- Tokens are not persisted across app restarts (memory only).

## 5) Error handling

- Login errors map to user-friendly messages (401, 400, timeouts).
- Registration errors surface validation messages from the backend serializer.

## 6) Onboarding tie-in

- Onboarding state lives on the User profile (preferred_level, preferred_topics, onboarding_completed).
- The client checks onboarding after login and redirects accordingly.
- Preferences are saved via PATCH /api/me/.

## 7) ApiClient and AuthProvider roles

ApiClient is the network layer that owns the Dio instance, injects the JWT access token into requests, refreshes tokens on 401, and exposes all auth/profile calls used by the UI. AuthProvider is the state manager that calls ApiClient to log in or register, stores the current user in memory, exposes auth state and onboarding status to the router, and clears everything on logout.

## 8) What is NOT implemented

- No server-side logout or token revocation endpoint.
- No password reset or email verification flow.
- No persistent token storage (e.g., secure storage).
