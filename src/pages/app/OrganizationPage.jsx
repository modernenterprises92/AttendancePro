import { useEffect, useState } from 'react'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../context/useAuth'

const tabs = [
  { id: 'branches', label: 'Branches' },
  { id: 'departments', label: 'Departments' },
  { id: 'designations', label: 'Designations' },
  { id: 'employees', label: 'Employees' },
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
      ? 'id,employee_code,full_name,email,phone,employment_status,joining_date,branch_id,department_id,designation_id'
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
      ? 'id,employee_code,full_name,email,phone,employment_status,joining_date,branch_id,department_id,designation_id'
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
  }, [companyId, tab])

  async function addRow(event) {
    event.preventDefault()
    setError('')
    setSuccess('')
    const form = new FormData(event.currentTarget)
    let result

    if (tab === 'branches') {
      result = await supabase.from('company_branches').insert({
        company_id: companyId,
        name: form.get('name')?.toString().trim(),
        code: form.get('code')?.toString().trim() || null,
        address: form.get('address')?.toString().trim() || null,
        is_active: true,
      })
    } else if (tab === 'departments') {
      result = await supabase.from('departments').insert({
        company_id: companyId,
        name: form.get('name')?.toString().trim(),
        code: form.get('code')?.toString().trim() || null,
        is_active: true,
      })
    } else if (tab === 'designations') {
      result = await supabase.from('designations').insert({
        company_id: companyId,
        name: form.get('name')?.toString().trim(),
        code: form.get('code')?.toString().trim() || null,
        is_active: true,
      })
    } else {
      const employeeCode = form.get('employeeCode')?.toString().trim()
      const fullName = form.get('fullName')?.toString().trim()
      if (!employeeCode || !fullName) {
        setError('Employee code and full name are required.')
        return
      }
      result = await supabase.from('employees').insert({
        company_id: companyId,
        employee_code: employeeCode,
        full_name: fullName,
        email: form.get('email')?.toString().trim() || null,
        phone: form.get('phone')?.toString().trim() || null,
        branch_id: form.get('branchId')?.toString() || null,
        department_id: form.get('departmentId')?.toString() || null,
        designation_id: form.get('designationId')?.toString() || null,
        joining_date: form.get('joiningDate')?.toString() || null,
        employment_status: 'ACTIVE',
        salary_type: 'MONTHLY',
      })
    }

    if (result.error) setError(result.error.message)
    else {
      event.currentTarget.reset()
      setSuccess(`${tab === 'employees' ? 'Employee' : tab.slice(0, -1)} added successfully.`)
      await loadRelated()
      await loadRows()
    }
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

  const filteredRows = rows.filter((row) => {
    const haystack = tab === 'employees'
      ? `${row.employee_code ?? ''} ${row.full_name ?? ''} ${row.email ?? ''}`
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
              onClick={() => { setTab(item.id); setQuery('') }}
              className={`rounded-lg px-4 py-2 text-sm font-semibold ${tab === item.id ? 'bg-cyan-500 text-slate-950' : 'border border-slate-700 text-slate-300'}`}
            >
              {item.label}
            </button>
          ))}
        </div>

        {error && <div role="alert" className="mt-5 rounded-lg border border-red-800 bg-red-950/40 p-3 text-sm text-red-200">{error}</div>}
        {success && <div role="status" className="mt-5 rounded-lg border border-emerald-800 bg-emerald-950/40 p-3 text-sm text-emerald-200">{success}</div>}

        <div className="mt-6 grid gap-6 lg:grid-cols-[0.75fr_1.25fr]">
          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
            <h2 className="text-xl font-semibold">Add {tab === 'employees' ? 'employee' : tab.slice(0, -1)}</h2>
            <form onSubmit={addRow} className="mt-4 space-y-3">
              {tab === 'employees' ? (
                <>
                  <label className="block text-sm">Employee code
                    <input name="employeeCode" required placeholder="e.g. EMP-011" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Full name
                    <input name="fullName" required placeholder="Employee's full name" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Sign-in email
                    <input name="email" type="email" placeholder="employee@example.com" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <p className="-mt-2 text-xs text-slate-400">Use the employee's verified sign-in email. Their account links when they sign in.</p>
                  <label className="block text-sm">Phone number
                    <input name="phone" type="tel" placeholder="Employee's phone number" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Joining date
                    <input name="joiningDate" type="date" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Branch
                    <select name="branchId" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                      <option value="">Select a branch</option>
                      {branches.map((branch) => <option key={branch.id} value={branch.id}>{branch.name}</option>)}
                    </select>
                  </label>
                  <label className="block text-sm">Department
                    <select name="departmentId" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                      <option value="">Select a department</option>
                      {departments.map((department) => <option key={department.id} value={department.id}>{department.name}</option>)}
                    </select>
                  </label>
                  <label className="block text-sm">Designation
                    <select name="designationId" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5">
                      <option value="">Select a designation</option>
                      {designations.map((designation) => <option key={designation.id} value={designation.id}>{designation.name}</option>)}
                    </select>
                  </label>
                </>
              ) : (
                <>
                  <label className="block text-sm">Name
                    <input name="name" required placeholder="Name" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  <label className="block text-sm">Code
                    <input name="code" placeholder="Code" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                  </label>
                  {tab === 'branches' && (
                    <label className="block text-sm">Address
                      <textarea name="address" placeholder="Address" rows="3" className="mt-1 w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2.5" />
                    </label>
                  )}
                </>
              )}
              <button type="submit" className="w-full rounded-lg bg-cyan-500 px-4 py-2.5 font-semibold text-slate-950">Add</button>
            </form>
          </section>

          <section className="rounded-xl border border-slate-800 bg-slate-900 p-5">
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
                          <th className="p-2">Code</th><th className="p-2">Name</th><th className="p-2">Email</th><th className="p-2">Status</th>
                        </>
                      ) : (
                        <>
                          <th className="p-2">Name</th><th className="p-2">Code</th><th className="p-2">Status</th>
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
