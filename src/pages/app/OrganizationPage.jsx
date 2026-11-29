import { useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'

const tabs = [
  { id: 'branches', label: 'Branches' },
  { id: 'departments', label: 'Departments' },
  { id: 'designations', label: 'Designations' },
  { id: 'employees', label: 'Employees' },
  { id: 'geofences', label: 'Geofences' },
]

export default function OrganizationPage() {
  const { activeMembership } = useAuth()
  const companyId = activeMembership?.company_id
  const [tab, setTab] = useState('employees')
  const [rows, setRows] = useState([])
  const [branches, setBranches] = useState([])
  const [departments, setDepartments] = useState([])
  const [designations, setDesignations] = useState([])
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState('')
  const [success, setSuccess] = useState('')
  const [query, setQuery] = useState('')
  const [editingRow, setEditingRow] = useState(null)
  const [geofenceBranches, setGeofenceBranches] = useState([])

  async function loadRelated() {
    if (!companyId) return
    const [branchResult, departmentResult, designationResult] = await Promise.all([
      supabase.from('company_branches').select('id,name,code,address,is_active').eq('company_id', companyId).order('name'),
      supabase.from('departments').select('id,name,code,is_active').eq('company_id', companyId).order('name'),
      supabase.from('designations').select('id,name,code,is_active').eq('company_id', companyId).order('name'),
    ])
    setBranches(branchResult.data ?? [])
    setDepartments(departmentResult.data ?? [])
    setDesignations(designationResult.data ?? [])
  }

  async function loadRows(nextTab = tab) {
    if (!companyId) return
    setLoading(true)
    setError('')
    const table = nextTab === 'branches'
      ? 'company_branches'
      : nextTab
    const select = nextTab === 'employees'
      ? 'id,employee_code,full_name,email,phone,employment_status,joining_date,branch_id,department_id,designation_id,biometric_enrollment_status,biometric_deletion_pending'
      : nextTab === 'branches'
        ? 'id,name,code,address,is_active'
        : nextTab === 'geofences'
          ? 'id,name,branch_id,latitude,longitude,radius_meters,is_active'
        : 'id,name,code,is_active'

    const { data, error: loadError } = await supabase
      .from(table)
      .select(select)
      .eq('company_id', companyId)
      .order(nextTab === 'employees' ? 'full_name' : 'name')

    if (loadError) setError(loadError.message)
    else setRows(data ?? [])
    setLoading(false)
  }

  useEffect(() => {
    if (!companyId) return

    Promise.all([
      supabase.from('company_branches').select('id,name,code,address,is_active').eq('company_id', companyId).order('name'),
      supabase.from('departments').select('id,name,code,is_active').eq('company_id', companyId).order('name'),
      supabase.from('designations').select('id,name,code,is_active').eq('company_id', companyId).order('name'),
    ]).then(([branchResult, departmentResult, designationResult]) => {
      setBranches(branchResult.data ?? [])
      setDepartments(departmentResult.data ?? [])
      setDesignations(designationResult.data ?? [])
    })

    const table = tab === 'branches' ? 'company_branches' : tab
    const select = tab === 'employees'
      ? 'id,employee_code,full_name,email,phone,employment_status,joining_date,branch_id,department_id,designation_id,biometric_enrollment_status,biometric_deletion_pending'
      : tab === 'branches'
        ? 'id,name,code,address,is_active'
        : tab === 'geofences'
          ? 'id,name,branch_id,latitude,longitude,radius_meters,is_active'
        : 'id,name,code,is_active'

    supabase
      .from(table)
      .select(select)
      .eq('company_id', companyId)
      .order(tab === 'employees' ? 'full_name' : 'name')
      .then(({ data, error: loadError }) => {
        if (loadError) setError(loadError.message)
        else setRows(data ?? [])
        setLoading(false)
      })
    if (tab === 'geofences') {
      supabase.from('company_branches')
        .select('id,name')
        .eq('company_id', companyId)
        .eq('is_active', true)
        .order('name')
        .then(({ data, error: branchError }) => {
          if (branchError) setError(branchError.message)
          else setGeofenceBranches(data ?? [])
        })
    }
  }, [companyId, tab])

  async function addRow(event) {
    event.preventDefault()
    const formElement = event.currentTarget
    setError('')
    setSuccess('')
    const form = new FormData(event.currentTarget)
    let table = tab
    let values

    if (tab === 'branches') {
      table = 'company_branches'
      values = {
        name: form.get('name')?.toString().trim(),
        code: form.get('code')?.toString().trim() || null,
        address: form.get('address')?.toString().trim() || null,
      }
    } else if (tab === 'geofences') {
      const latitude = Number(form.get('latitude'))
      const longitude = Number(form.get('longitude'))
      const radius = Number(form.get('radius'))
      if (
        !Number.isFinite(latitude) || latitude < -90 || latitude > 90 ||
        !Number.isFinite(longitude) || longitude < -180 || longitude > 180 ||
        !Number.isInteger(radius) || radius < 1 || radius > 100000
      ) {
        setError('Enter valid coordinates and a radius from 1 to 100,000 meters.')
        return
      }
      values = {
        name: form.get('name')?.toString().trim(),
        branch_id: form.get('branchId')?.toString() || null,
        latitude,
        longitude,
        radius_meters: radius,
      }
    } else if (tab === 'departments' || tab === 'designations') {
      values = {
        name: form.get('name')?.toString().trim(),
        code: form.get('code')?.toString().trim() || null,
      }
    } else {
      const employeeCode = form.get('employeeCode')?.toString().trim()
      const fullName = form.get('fullName')?.toString().trim()
      if (!employeeCode || !fullName) {
        setError('Employee code and full name are required.')
        return
      }
      values = {
        employee_code: employeeCode,
        full_name: fullName,
        email: form.get('email')?.toString().trim() || null,
        phone: form.get('phone')?.toString().trim() || null,
        branch_id: form.get('branchId')?.toString() || null,
        department_id: form.get('departmentId')?.toString() || null,
        designation_id: form.get('designationId')?.toString() || null,
        joining_date: form.get('joiningDate')?.toString() || null,
        ...(!editingRow ? { employment_status: 'ACTIVE', salary_type: 'MONTHLY' } : {}),
      }
    }

    const insertValues = { ...values, company_id: companyId }
    if (tab !== 'employees' && tab !== 'geofences') insertValues.is_active = true
    const result = editingRow
      ? await supabase.from(table).update(values).eq('id', editingRow.id).eq('company_id', companyId)
      : await supabase.from(table).insert(insertValues)

    if (result.error) setError(result.error.message)
    else {
      formElement.reset()
      setSuccess(`${tab === 'employees' ? 'Employee' : tab.slice(0, -1)} ${editingRow ? 'updated' : 'added'} successfully.`)
      setEditingRow(null)
      await loadRelated()
      await loadRows()
    }
  }

  function startEditing(row) {
    setEditingRow(row)
    setError('')
    setSuccess('')
  }

  async function deleteRow(row) {
    const label = tab === 'employees' ? row.full_name : row.name
    if (!window.confirm(`Permanently delete "${label}"? This action cannot be undone.`)) return

    setError('')
    setSuccess('')
    const result = tab === 'employees'
      ? await supabase.rpc('delete_employee_if_unreferenced', {
          p_company_id: companyId,
          p_employee_id: row.id,
        })
      : await supabase
        .from(tab === 'branches' ? 'company_branches' : tab)
        .delete()
        .eq('id', row.id)
        .eq('company_id', companyId)

    if (result.error) {
      setError(result.error.message)
      return
    }

    setEditingRow(null)
    setSuccess(`${tab === 'employees' ? 'Employee' : tab.slice(0, -1)} permanently deleted.`)
    await loadRelated()
    await loadRows()
  }

  async function toggleActive(row) {
    setError('')
    const table = tab === 'branches' ? 'company_branches' : tab
    const { error: updateError } = await supabase
      .from(table)
      .update({ is_active: !row.is_active })
      .eq('id', row.id)
      .eq('company_id', companyId)
    if (updateError) setError(updateError.message)
    else await loadRows()
  }

  async function toggleEmployeeAccess(row) {
    const isActive = row.employment_status === 'ACTIVE'
    const action = isActive ? 'deactivate' : 'reactivate'
    const confirmation = isActive
      ? `Deactivate ${row.full_name}? Their employee access will be disabled. Their login account and attendance/payroll history will be kept.`
      : `Reactivate ${row.full_name}'s employee access?`
    if (!window.confirm(confirmation)) return

    setError('')
    setSuccess('')
    const { error: statusError } = await supabase.rpc('set_employee_access_status', {
      p_company_id: companyId,
      p_employee_id: row.id,
      p_is_active: !isActive,
    })
    if (statusError) {
      setError(statusError.message)
      return
    }

    if (editingRow?.id === row.id) setEditingRow(null)
    setSuccess(isActive
      ? 'Employee access deactivated. Account and history were retained.'
      : 'Employee access reactivated.')
    await loadRows()
  }

  async function retryBiometricDeletion(row) {
    setError('')
    setSuccess('')
    const result = await supabase.functions.invoke('manage-biometric-enrollment', {
      body: {
        action: 'retry_delete',
        company_id: companyId,
        employee_id: row.id,
      },
    })
    if (result.error) {
      setError(result.data?.error || result.error.message)
      return
    }
    setSuccess(`Provider biometric deletion confirmed for ${row.full_name}.`)
    await loadRows()
  }

  const filteredRows = rows.filter((row) => {
    const haystack = tab === 'employees'
      ? `${row.employee_code ?? ''} ${row.full_name ?? ''} ${row.email ?? ''}`
      : tab === 'geofences'
        ? `${row.name ?? ''} ${geofenceBranches.find((branch) => branch.id === row.branch_id)?.name ?? ''}`
      : `${row.name ?? ''} ${row.code ?? ''}`
    return haystack.toLowerCase().includes(query.toLowerCase())
  })

  return (
    <main className="min-h-screen bg-slate-950 px-4 py-8 text-slate-100">
      <div className="mx-auto max-w-6xl">
        <p className="text-sm font-semibold uppercase tracking-widest text-cyan-400">Company administration</p>
        <h1 className="mt-2 text-3xl font-bold">Organization</h1>

        <div className="mt-6 flex flex-wrap gap-2">
          {tabs.map((item) => (
            <button
              key={item.id}
              type="button"
              onClick={() => { setTab(item.id); setQuery(''); setEditingRow(null) }}
              className={`rounded-lg px-4 py-2 text-sm font-semibold ${tab === item.id ? 'bg-cyan-500 text-slate-950' : 'border border-slate-700 text-slate-300'}`}
            >
              {item.label}
            </button>
          ))}
        </div>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}

        <div className={`mt-6 grid gap-6 ${tab === 'geofences' ? '' : 'lg:grid-cols-[0.75fr_1.25fr]'}`}>
          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <h2 className="text-xl font-semibold">{editingRow ? 'Edit' : 'Add'} {tab === 'employees' ? 'employee' : tab.slice(0, -1)}</h2>
            <form key={`${tab}-${editingRow?.id ?? 'new'}`} onSubmit={addRow} className="mt-4 space-y-3">
              {tab === 'employees' ? (
                <>
                  <label className="block text-sm">Employee code
                    <input name="employeeCode" required defaultValue={editingRow?.employee_code ?? ''} placeholder="e.g. EMP-011" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Full name
                    <input name="fullName" required defaultValue={editingRow?.full_name ?? ''} placeholder="Employee's full name" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Sign-in email
                    <input name="email" type="email" defaultValue={editingRow?.email ?? ''} placeholder="employee@example.com" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <p className="-mt-2 text-xs text-slate-400">Use the employee's verified sign-in email. Their account links when they sign in.</p>
                  <label className="block text-sm">Phone number
                    <input name="phone" type="tel" defaultValue={editingRow?.phone ?? ''} placeholder="Employee's phone number" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Joining date
                    <input name="joiningDate" type="date" defaultValue={editingRow?.joining_date ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  {editingRow && <p className="text-sm text-slate-400">Employee access: {editingRow.employment_status}</p>}
                  <label className="block text-sm">Branch
                    <select name="branchId" defaultValue={editingRow?.branch_id ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                      <option value="">Select a branch</option>
                      {branches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
                    </select>
                  </label>
                  <label className="block text-sm">Department
                    <select name="departmentId" defaultValue={editingRow?.department_id ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                      <option value="">Select a department</option>
                      {departments.map((department) => <option key={department.id} value={department.id}>{department.name}</option>)}
                    </select>
                  </label>
                  <label className="block text-sm">Designation
                    <select name="designationId" defaultValue={editingRow?.designation_id ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                      <option value="">Select a designation</option>
                      {designations.map((designation) => <option key={designation.id} value={designation.id}>{designation.name}</option>)}
                    </select>
                  </label>
                </>
              ) : tab === 'geofences' ? (
                <>
                  <label className="block text-sm">Geofence name
                    <input name="name" required maxLength="120" defaultValue={editingRow?.name ?? ''} placeholder="Main office" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Branch
                    <select name="branchId" defaultValue={editingRow?.branch_id ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                      <option value="">Company-wide</option>
                      {geofenceBranches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
                    </select>
                  </label>
                  <div className="grid grid-cols-2 gap-3">
                    <label className="block text-sm">Latitude
                      <input name="latitude" type="number" step="any" min="-90" max="90" required defaultValue={editingRow?.latitude ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                    <label className="block text-sm">Longitude
                      <input name="longitude" type="number" step="any" min="-180" max="180" required defaultValue={editingRow?.longitude ?? ''} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                  </div>
                  <label className="block text-sm">Radius (meters)
                    <input name="radius" type="number" min="1" max="100000" required defaultValue={editingRow?.radius_meters ?? 100} className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                </>
              ) : (
                <>
                  <label className="block text-sm">Name
                    <input name="name" required defaultValue={editingRow?.name ?? ''} placeholder="Name" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Code
                    <input name="code" defaultValue={editingRow?.code ?? ''} placeholder="Code" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  {tab === 'branches' && (
                    <label className="block text-sm">Address
                      <textarea name="address" defaultValue={editingRow?.address ?? ''} placeholder="Address" rows="3" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                  )}
                </>
              )}
              <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">{editingRow ? 'Save changes' : 'Add'}</button>
              {editingRow && (
                <button type="button" onClick={() => setEditingRow(null)} className="w-full rounded-lg border border-slate-700 px-4 py-2 text-sm">
                  Cancel edit
                </button>
              )}
            </form>
          </section>

          <section className={`rounded-xl border border-slate-800 bg-slate-900 p-5 ${tab === 'geofences' ? 'lg:col-span-2' : ''}`}>
            <div className="flex items-center justify-between gap-3">
              <h2 className="text-xl font-semibold">{tabs.find((item) => item.id === tab)?.label}</h2>
              <input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search" className="w-44 rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm" />
            </div>

            {loading ? (
              <p className="mt-5 text-sm text-slate-400">Loading...</p>
            ) : filteredRows.length === 0 ? (
              <p className="mt-5 text-sm text-slate-400">No records found.</p>
            ) : (
              <div className="mt-4 overflow-x-auto">
                <table className="w-full text-left text-sm">
                  <thead className="text-slate-400">
                    <tr>
                      {tab === 'employees' ? (
                        <>
                          <th className="p-2">Code</th><th className="p-2">Name</th><th className="p-2">Email</th><th className="p-2">Status</th><th className="p-2">Face enrollment</th><th className="p-2">Actions</th>
                        </>
                      ) : tab === 'geofences' ? (
                        <>
                          <th className="p-2">Name</th><th className="p-2">Branch</th><th className="p-2">Coordinates</th><th className="p-2">Radius</th><th className="p-2">Actions</th>
                        </>
                      ) : (
                        <>
                          <th className="p-2">Name</th><th className="p-2">Code</th><th className="p-2">Status</th><th className="p-2">Actions</th>
                        </>
                      )}
                    </tr>
                  </thead>
                  <tbody>
                    {filteredRows.map((row) => (
                      tab === 'employees' ? (
                        <tr key={row.id} className="border-t border-slate-800">
                          <td className="p-2">{row.employee_code}</td>
                          <td className="p-2 font-medium">{row.full_name}</td>
                          <td className="p-2 text-slate-400">{row.email || '-'}</td>
                          <td className="p-2">{row.employment_status}</td>
                          <td className="p-2">
                            {row.biometric_deletion_pending ? (
                              <button type="button" onClick={() => retryBiometricDeletion(row)} className="rounded-md border border-amber-800 px-2 py-1 text-xs text-amber-300">
                                Deletion pending · Retry
                              </button>
                            ) : row.biometric_enrollment_status ?? 'NOT_ENROLLED'}
                          </td>
                          <td className="p-2">
                            <div className="flex gap-2">
                              <button type="button" onClick={() => toggleEmployeeAccess(row)} className={`rounded-md border px-2 py-1 text-xs ${row.employment_status === 'ACTIVE' ? 'border-amber-800 text-amber-300' : 'border-emerald-800 text-emerald-300'}`}>
                                {row.employment_status === 'ACTIVE' ? 'Deactivate' : 'Reactivate'}
                              </button>
                              <button type="button" onClick={() => startEditing(row)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">Edit</button>
                              <button type="button" onClick={() => deleteRow(row)} className="rounded-md border border-red-800 px-2 py-1 text-xs text-red-300">Delete</button>
                            </div>
                          </td>
                        </tr>
                      ) : tab === 'geofences' ? (
                        <tr key={row.id} className="border-t border-slate-800">
                          <td className="p-2 font-medium">{row.name}</td>
                          <td className="p-2">{geofenceBranches.find((branch) => branch.id === row.branch_id)?.name ?? 'Company-wide'}</td>
                          <td className="p-2 text-slate-400">{row.latitude}, {row.longitude}</td>
                          <td className="p-2">{row.radius_meters} m</td>
                          <td className="p-2">
                            <div className="flex gap-2">
                              <button type="button" onClick={() => toggleActive(row)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">{row.is_active ? 'Active' : 'Inactive'}</button>
                              <button type="button" onClick={() => startEditing(row)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">Edit</button>
                              <button type="button" onClick={() => deleteRow(row)} className="rounded-md border border-red-800 px-2 py-1 text-xs text-red-300">Delete</button>
                            </div>
                          </td>
                        </tr>
                      ) : (
                        <tr key={row.id} className="border-t border-slate-800">
                          <td className="p-2 font-medium">{row.name}</td>
                          <td className="p-2 text-slate-400">{row.code || '-'}</td>
                          <td className="p-2">
                            <button type="button" onClick={() => toggleActive(row)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">
                              {row.is_active ? 'Active' : 'Inactive'}
                            </button>
                          </td>
                          <td className="p-2">
                            <div className="flex gap-2">
                              <button type="button" onClick={() => startEditing(row)} className="rounded-md border border-slate-700 px-2 py-1 text-xs">Edit</button>
                              <button type="button" onClick={() => deleteRow(row)} className="rounded-md border border-red-800 px-2 py-1 text-xs text-red-300">Delete</button>
                            </div>
                          </td>
                        </tr>
                      )
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        </div>
      </div>
    </main>
  )
}
