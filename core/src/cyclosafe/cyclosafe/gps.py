# Created on Tue Aug 05 2025
# Updated on Mon Oct 26 2026
#
#  This file is part of Cyclosafe
# Copyright (c) 2025 Nicolas Pirard @Anvently
#
# This software is governed by the CeCILL license under French law and
# abiding by the rules of distribution of free software. You can use,
# modify and/or redistribute the software under the terms of the CeCILL
# license as circulated by CEA, CNRS and INRIA at:
# https://cecill.info/licences/Licence_CeCILL-B_V1-en.html

import threading, time
import rclpy
from rclpy.node import Node
from rclpy.executors import ExternalShutdownException
from rcl_interfaces.msg import ParameterDescriptor
from cyclosafe_interfaces.msg import NavSatInfo
from sensor_msgs.msg import NavSatStatus
import gps, gps.client

"""
The GPS serial port is read exclusively by gpsd (which also provides the time to chrony).
This node is a gpsd client: it reads the TPV (position, speed) and SKY (satellites, DOP) JSON reports.
A message is published each time a TPV is received.

TPV.mode: 0 = unknown, 1 = no fix, 2 = 2D fix, 3 = 3D fix
SKY.satellites[].gnssid: 0 = GPS, 1 = SBAS, 2 = Galileo, 3 = BeiDou, 5 = QZSS, 6 = GLONASS
"""

GNSSID_TO_SERVICE = {
	0: NavSatStatus.SERVICE_GPS,
	2: NavSatStatus.SERVICE_GALILEO,
	3: NavSatStatus.SERVICE_COMPASS,
	6: NavSatStatus.SERVICE_GLONASS,
}

RETRY_PERIOD = 10.0

class GPSPublisher(Node):

	def __init__(self):
		super().__init__('gps')
		self.declare_parameter('host', '127.0.0.1', ParameterDescriptor(description="gpsd host"))
		self.declare_parameter('gpsd_port', '2947', ParameterDescriptor(description="gpsd port"))
		self.declare_parameter('start_time', 0.0, ParameterDescriptor(description="Time to be used as the beginning of the simulation. Float value of seconds since epoch."))
		self.host = self.get_parameter('host').get_parameter_value().string_value
		self.gpsd_port = self.get_parameter('gpsd_port').get_parameter_value().string_value
		self.status = NavSatStatus()

		self.reset()
		self.pub = self.create_publisher(NavSatInfo, 'gps', 10)
		threading.Thread(target=self.read_loop, daemon=True).start()

	def reset(self):
		self.clear_fix()
		self.hdop = float('NaN')
		self.pdop = float('NaN')
		self.active_sat = 0
		self.status.service = 0

	def clear_fix(self):
		self.status.status = NavSatStatus.STATUS_NO_FIX
		self.latitude = float('NaN')
		self.longitude = float('NaN')
		self.altitude = float('NaN')
		self.ground_speed = float('NaN') # km/h

	def read_loop(self):
		"""Runs in its own thread: blocks until gpsd sends a report. Nothing is published
		while the GPS is silent."""
		while rclpy.ok():
			session = None
			try:
				session = gps.gps(host=self.host, port=self.gpsd_port, mode=gps.WATCH_ENABLE | gps.WATCH_JSON)
				self.get_logger().info(f"connected to gpsd on {self.host}:{self.gpsd_port}")
				self.reset()
				while self.read_report(session):
					pass
				raise ConnectionError("connection to gpsd lost")

			except Exception as e:
				# The node is being stopped
				if not rclpy.ok():
					return
				self.get_logger().error(f"Failed to read from gpsd: {e!r}\nRetrying...")
			finally:
				if session:
					session.close()
			time.sleep(RETRY_PERIOD)

	def read_report(self, session) -> bool:
		"""Wait for a report and handle it. Return False if the connection is lost."""
		try:
			if session.read() != 0:
				return False
		except gps.client.json_error as e:
			# Does not inherit from Exception: would silently end the thread
			self.get_logger().warn(f"Invalid report from gpsd ignored: {e.explanation}")
			return True
		# Empty after a partial read: session.data still holds the previous report
		if session.response:
			self.parse(session.data)
		return True

	def parse(self, report):
		report_class = report.get('class')
		if report_class == 'TPV':
			if report.get('mode', 0) >= 2:
				self.status.status = NavSatStatus.STATUS_FIX
				self.latitude = report.get('lat', float('NaN'))
				self.longitude = report.get('lon', float('NaN'))
				self.altitude = report.get('altMSL', report.get('alt', float('NaN')))
				speed = report.get('speed') # m/s
				self.ground_speed = speed * 3.6 if speed is not None else float('NaN')
			else:
				self.clear_fix()
			self.publish()
		elif report_class == 'SKY':
			# gpsd may send partial SKY reports: only update the fields present
			if 'hdop' in report:
				self.hdop = report['hdop']
			if 'pdop' in report:
				self.pdop = report['pdop']
			satellites = report.get('satellites')
			if satellites is not None:
				used = [sat for sat in satellites if sat.get('used')]
				self.active_sat = len(used)
				self.status.service = 0
				for sat in used:
					self.status.service |= GNSSID_TO_SERVICE.get(sat.get('gnssid'), 0)
			elif 'uSat' in report:
				self.active_sat = report['uSat']

	def publish(self):
		msg = NavSatInfo(
			latitude=self.latitude, longitude = self.longitude, altitude = self.altitude,
			hdop = self.hdop, pdop = self.pdop,
			ground_speed = self.ground_speed, actives_sat = self.active_sat, status = self.status
		)
		msg.header.stamp = self.get_clock().now().to_msg()
		self.get_logger().debug(
			f"lat={msg.latitude},\
lon={msg.longitude},\
alt={self.altitude},\
speed={self.ground_speed},\
actives={self.active_sat},\
hdop={self.hdop},\
pdop={self.pdop}")
		self.pub.publish(msg)


def main(args=None):
	try:
		rclpy.init(args=args)
		sensor_publisher = GPSPublisher()
		rclpy.spin(sensor_publisher)

	except (KeyboardInterrupt, ExternalShutdownException):
		pass


if __name__ == '__main__':
	main()
