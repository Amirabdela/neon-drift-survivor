# Inductive Car

A project that demonstrates wireless power transfer using electromagnetic induction to power a miniature vehicle without direct electrical contact.

## Overview

Inductive Car explores the principles of inductive charging and contactless energy transmission. The system transfers electrical energy from a transmitter coil to a receiver coil mounted on a vehicle through electromagnetic induction.

This project provides a practical demonstration of technologies used in wireless charging systems and future electric vehicle charging infrastructure.

## Features

* Wireless power transfer
* Contactless vehicle operation
* Electromagnetic induction demonstration
* Modular hardware design
* Educational and research-oriented implementation

## Hardware Components

* Arduino Uno/Nano (optional)
* Transmitter coil
* Receiver coil

* MOSFET driver circuit
* DC power supply
* DC motor
* Vehicle chassis
* Rectifier circuit
* Passive electronic components

## Working Principle

1. The transmitter coil is driven by an alternating current source.
2. A magnetic field is generated around the transmitter.
3. The receiver coil captures the magnetic flux.
4. Voltage is induced in the receiver coil.
5. The received energy is rectified and supplied to the motor.
6. The vehicle operates without a direct wired power connection.

## Repository Structure

```text
inductive-car/
├── src/
├── hardware/
├── docs/
├── images/
└── README.md
```

## Getting Started

### Clone the Repository

```bash
git clone https://github.com/Amirabdela/inductive-car.git
cd inductive-car
```

### Setup

1. Assemble the transmitter circuit.
2. Build the receiver module.
3. Mount the receiver on the vehicle.
4. Verify coil alignment.
5. Test power transfer and vehicle operation.

## Applications

* Wireless charging research
* Embedded systems education
* Power electronics projects
* Electromagnetic induction demonstrations
* Electric vehicle charging concepts

## Future Work

* Improve power transfer efficiency
* Implement automatic alignment mechanisms
* Add battery charging capability
* Develop dynamic charging tracks
* Integrate monitoring and diagnostics

## Contributing

Contributions are welcome. Feel free to submit issues, suggestions, or pull requests.

## Author

Amir Abdela

## License

This project is licensed under the MIT License.
