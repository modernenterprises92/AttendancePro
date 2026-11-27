import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom'
import { AuthProvider } from './context/AuthContext'
import { ProtectedRoute } from './components/auth/ProtectedRoute'
import { PublicOnlyRoute } from './components/auth/PublicOnlyRoute'
import LoginPage from './pages/auth/LoginPage'
import SignUpPage from './pages/auth/SignUpPage'
import DashboardPage from './pages/app/DashboardPage'
import CompanyApplicationPage from './pages/app/CompanyApplicationPage'
import SuperAdminApplicationsPage from './pages/app/SuperAdminApplicationsPage'
import OrganizationPage from './pages/app/OrganizationPage'
import AttendancePage from './pages/app/AttendancePage'
import LeaveShiftPage from './pages/app/LeaveShiftPage'
import PayrollPage from './pages/app/PayrollPage'
import SubscriptionPage from './pages/app/SubscriptionPage'

export default function App() {
  return (
    <BrowserRouter>
      <AuthProvider>
        <Routes>
          <Route element={<PublicOnlyRoute />}>
            <Route path="/login" element={<LoginPage />} />
            <Route path="/signup" element={<SignUpPage />} />
          </Route>

          <Route element={<ProtectedRoute />}>
            <Route path="/app" element={<DashboardPage />} />
            <Route path="/app/company/application" element={<CompanyApplicationPage />} />
            <Route path="/app/attendance" element={<AttendancePage />} />
            <Route path="/app/leave" element={<LeaveShiftPage />} />
          </Route>
          <Route element={<ProtectedRoute roles={['COMPANY_ADMIN']} />}>
            <Route path="/app/company/organization" element={<OrganizationPage />} />
            <Route path="/app/payroll" element={<PayrollPage />} />
            <Route path="/app/subscription" element={<SubscriptionPage />} />
          </Route>
          <Route element={<ProtectedRoute superAdmin />}>
            <Route path="/app/platform/applications" element={<SuperAdminApplicationsPage />} />
          </Route>

          <Route path="/" element={<Navigate to="/app" replace />} />
          <Route path="*" element={<Navigate to="/app" replace />} />
        </Routes>
      </AuthProvider>
    </BrowserRouter>
  )
}
