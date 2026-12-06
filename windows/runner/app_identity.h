#ifndef RUNNER_APP_IDENTITY_H_
#define RUNNER_APP_IDENTITY_H_

#ifdef FLUXLOC_WINDOWS
#define APP_PRODUCT_NAME "FluxLoc"
#define APP_COMPANY_NAME "FluxLoc"
#define APP_WINDOW_TITLE L"FluxLoc"
#define APP_ORIGINAL_FILENAME "FluxLoc.exe"
#else
#define APP_PRODUCT_NAME "FluxDO"
#define APP_COMPANY_NAME "com.example"
#define APP_WINDOW_TITLE L"FluxDO"
#define APP_ORIGINAL_FILENAME "fluxdo.exe"
#endif

#endif  // RUNNER_APP_IDENTITY_H_
