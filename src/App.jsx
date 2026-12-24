import { lazy, Suspense } from 'react'
import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom'
import { AuthProvider } from './context/AuthContext'
import { ThemeProvider } from './context/ThemeContext'
import { HelpManualProvider } from './components/HelpManualContext'
import { ProtectedRoute } from './components/auth/ProtectedRoute'
import { PublicOnlyRoute } from './components/auth/PublicOnlyRoute'
import InstallAppPrompt from './components/pwa/InstallAppPrompt'

const AppLayout = lazy(() => import('./layouts/AppLayout'))
const LoginPage = lazy(() => import('./pages/auth/LoginPage'))
const PasswordResetPage = lazy(() => import('./pages/auth/PasswordResetPage'))
const SignUpPage = lazy(() => import('./pages/auth/SignUpPage'))
const DashboardPage = lazy(() => import('./pages/app/DashboardPage'))
const CompanyApplicationPage = lazy(() => import('./pages/app/CompanyApplicationPage'))
const SuperAdminApplicationsPage = lazy(() => import('./pages/app/SuperAdminApplicationsPage'))
const PlatformPlansPage = lazy(() => import('./pages/app/PlatformPlansPage'))
const PlatformCompaniesPage = lazy(() => import('./pages/app/PlatformCompaniesPage'))
const PlatformBackupSettingsPage = lazy(() => import('./pages/app/PlatformBackupSettingsPage'))
const OrganizationPage = lazy(() => import('./pages/app/OrganizationPage'))
const AttendancePage = lazy(() => import('./pages/app/AttendancePage'))
const LeaveShiftPage = lazy(() => import('./pages/app/LeaveShiftPage'))
const PayrollPage = lazy(() => import('./pages/app/PayrollPage'))
const ReportsPage = lazy(() => import('./pages/app/ReportsPage'))
const MyPayslipsPage = lazy(() => import('./pages/app/MyPayslipsPage'))
const SubscriptionPage = lazy(() => import('./pages/app/SubscriptionPage'))
const PublicQrPunchPage = lazy(() => import('./pages/public/PublicQrPunchPage'))

export default function App() {
  return (
    <ThemeProvider>
      <BrowserRouter>
        <HelpManualProvider>
          <AuthProvider>
            <InstallAppPrompt />
            <Suspense
              fallback={(
                <div className="flex min-h-screen items-center justify-center bg-slate-950">
                  <div className="h-9 w-9 animate-spin rounded-full border-2 border-slate-700 border-t-cyan-400" />
                  <span className="sr-only">Loading page</span>
                </div>
              )}
            >
              <Routes>
                <Route path="/qr-punch" element={<PublicQrPunchPage />} />
                <Route path="/q/:qrToken" element={<PublicQrPunchPage />} />
                <Route path="/reset-password" element={<PasswordResetPage />} />
                <Route element={<PublicOnlyRoute />}>
                  <Route path="/login" element={<LoginPage />} />
                  <Route path="/signup" element={<SignUpPage />} />
                </Route>
                <Route element={<ProtectedRoute />}>
                  <Route path="/app" element={<AppLayout />}>
                    <Route index element={<DashboardPage />} />
                    <Route path="company/application" element={<CompanyApplicationPage />} />
                    <Route path="attendance" element={<AttendancePage />} />
                    <Route path="leave" element={<LeaveShiftPage />} />
                    <Route element={<ProtectedRoute roles={['COMPANY_ADMIN','MANAGER','EMPLOYEE']} />}>
                      <Route path="my-payslips" element={<MyPayslipsPage />} />
                    </Route>
                    <Route element={<ProtectedRoute roles={['COMPANY_ADMIN']} />}>
                      <Route path="company/organization" element={<OrganizationPage />} />
                      <Route path="payroll" element={<PayrollPage />} />
                      <Route path="reports" element={<ReportsPage />} />
                      <Route path="subscription" element={<SubscriptionPage />} />
                    </Route>
                    <Route element={<ProtectedRoute superAdmin />}>
                      <Route path="platform/companies" element={<PlatformCompaniesPage />} />
                      <Route path="platform/applications" element={<SuperAdminApplicationsPage />} />
                      <Route path="platform/plans" element={<PlatformPlansPage />} />
                      <Route path="platform/backup" element={<PlatformBackupSettingsPage />} />
                    </Route>
                  </Route>
                </Route>
                <Route path="/" element={<Navigate to="/app" replace />} />
                <Route path="*" element={<Navigate to="/app" replace />} />
              </Routes>
            </Suspense>
          </AuthProvider>
        </HelpManualProvider>
      </BrowserRouter>
    </ThemeProvider>
  )
}
