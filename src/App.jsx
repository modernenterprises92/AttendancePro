import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom'
import { AuthProvider } from './context/AuthContext'
import { ThemeProvider } from './context/ThemeContext'
import { ProtectedRoute } from './components/auth/ProtectedRoute'
import { PublicOnlyRoute } from './components/auth/PublicOnlyRoute'
import AppLayout from './layouts/AppLayout'
import LoginPage from './pages/auth/LoginPage'
import PasswordResetPage from './pages/auth/PasswordResetPage'
import SignUpPage from './pages/auth/SignUpPage'
import DashboardPage from './pages/app/DashboardPage'
import CompanyApplicationPage from './pages/app/CompanyApplicationPage'
import SuperAdminApplicationsPage from './pages/app/SuperAdminApplicationsPage'
import PlatformPlansPage from './pages/app/PlatformPlansPage'
import PlatformCompaniesPage from './pages/app/PlatformCompaniesPage'
import OrganizationPage from './pages/app/OrganizationPage'
import AttendancePage from './pages/app/AttendancePage'
import LeaveShiftPage from './pages/app/LeaveShiftPage'
import PayrollPage from './pages/app/PayrollPage'
import SubscriptionPage from './pages/app/SubscriptionPage'

export default function App() {
  return (
    <ThemeProvider>
      <BrowserRouter>
        <AuthProvider>
          <Routes>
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
              <Route element={<ProtectedRoute roles={['COMPANY_ADMIN']} />}>
                <Route path="company/organization" element={<OrganizationPage />} />
                <Route path="payroll" element={<PayrollPage />} />
                <Route path="subscription" element={<SubscriptionPage />} />
              </Route>
              <Route element={<ProtectedRoute superAdmin />}>
                <Route path="platform/companies" element={<PlatformCompaniesPage />} />
                <Route path="platform/applications" element={<SuperAdminApplicationsPage />} />
                <Route path="platform/plans" element={<PlatformPlansPage />} />
              </Route>
            </Route>
          </Route>
          <Route path="/" element={<Navigate to="/app" replace />} />
          <Route path="*" element={<Navigate to="/app" replace />} />
          </Routes>
        </AuthProvider>
      </BrowserRouter>
    </ThemeProvider>
  )
}
