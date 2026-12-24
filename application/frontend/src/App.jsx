import { Navigate, Route, Routes } from 'react-router-dom'
import Navbar from './components/Navbar'
import CartDrawer from './components/CartDrawer'
import Toasts from './components/Toasts'
import Footer from './components/Footer'
import Home from './pages/Home'
import Menu from './pages/Menu'
import Orders from './pages/Orders'
import OrderDetail from './pages/OrderDetail'
import { Login, Register, ResetPassword } from './pages/Auth'
import Account from './pages/Account'
import Staff from './pages/Staff'
import Admin from './pages/Admin'
import Chat from './pages/Chat'
import { useApp } from './store'

function Guard({ roles, children }) {
  const { user } = useApp()
  if (user === undefined) return <div className="page"><div className="spinner" /></div>
  if (!user) return <Navigate to="/login" replace />
  if (roles && !roles.includes(user.role)) return <Navigate to="/" replace />
  return children
}

export default function App() {
  const { user } = useApp()
  const accessKey = `${user?.id}-${user?.role}-${user?.store_id}`
  return (
    <>
      <Navbar />
      <main>
        <Routes>
          <Route path="/" element={<Home />} />
          <Route path="/menu" element={<Menu />} />
          <Route path="/login" element={<Login />} />
          <Route path="/reset-password" element={<ResetPassword />} />
          <Route path="/register" element={<Register />} />
          <Route path="/orders" element={<Guard><Orders /></Guard>} />
          <Route path="/orders/:code" element={<OrderDetail key={accessKey} />} />
          <Route path="/chat" element={<Guard><Chat key={accessKey} /></Guard>} />
          <Route path="/account" element={<Guard><Account /></Guard>} />
          <Route path="/staff" element={<Guard roles={['staff', 'admin']}><Staff key={accessKey} /></Guard>} />
          <Route path="/admin/*" element={<Guard roles={['admin']}><Admin /></Guard>} />
          <Route path="*" element={<div className="page empty"><h2>Không tìm thấy trang</h2></div>} />
        </Routes>
      </main>
      <Footer />
      <CartDrawer />
      <Toasts />
    </>
  )
}
